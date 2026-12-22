import asyncio
import inspect
import logging
from ..utils import protocol
from ..utils.config_parser import Config
from .vehicle_data_property import VehicleDataProperty, CalculatedVehicleDataProperty
from ..influxdb_service.influxdb_handler import InfluxDBHandler
from ..server.server import Server
from apscheduler.schedulers.asyncio import AsyncIOScheduler
from apscheduler.triggers.cron import CronTrigger
import aiohttp
from datetime import datetime, timedelta, timezone

logger = logging.getLogger("tesla_service.vehicle")

# The Teslemetry command (path under the car's URL, body) for each part and on of a
# TESLA_CAR_COMMAND. The lids use Teslemetry's closure, which takes the state wanted, where
# Tesla's actuate_trunk is a switch. The frunk has no motor to close it with.
_CAR_COMMANDS = {
    (protocol.CAR_LOCK, 1): ("command/door_lock", None),
    (protocol.CAR_LOCK, 0): ("command/door_unlock", None),
    (protocol.CAR_FRUNK, 1): ("custom_command/closure", {"frontTrunk": "open"}),
    (protocol.CAR_TRUNK, 1): ("custom_command/closure", {"rearTrunk": "open"}),
    (protocol.CAR_TRUNK, 0): ("custom_command/closure", {"rearTrunk": "close"}),
    (protocol.CAR_CHARGE_PORT, 1): ("command/charge_port_door_open", None),
    (protocol.CAR_CHARGE_PORT, 0): ("command/charge_port_door_close", None),
}


def _stream_batch(stream_data) -> bytes:
    '''
    Frames each property's stream data as one MSG_STREAM packet and joins them
    into a single write; properties without a value (None) are skipped.
    Arguments:
        stream_data (Iterable[bytes | None]): get_stream_data() results.
    '''
    return b"".join(
        protocol.frame(protocol.MSG_STREAM, entry)
        for entry in stream_data
        if entry is not None
    )


def _with_doors(vehicle_data: dict) -> dict:
    '''
    Splits the doors out of DoorState, the one field Teslemetry sends for all of
    them ({"DriverFront": true, ...}), into a field per door named as in
    config.json ("DoorDriverFront"), true while it is open.
    Arguments:
        vehicle_data (dict): One stream event's data, {field name: value}.
    '''
    doors = vehicle_data.get("DoorState")
    if not isinstance(doors, dict):
        return vehicle_data
    return vehicle_data | {f"Door{door}": is_open for door, is_open in doors.items()}


class Vehicle:
    def __init__(
        self,
        vin: str,
        influx_db_handler: InfluxDBHandler,
        server: Server,
        access_token: str,
        config: Config,
    ):
        self.__vin = vin
        self.__config = config
        self.__timezone = config.zone_info
        self.__data = {}
        self.__calculated_data_ids = {}
        self.__async_lock = asyncio.Lock()
        self.__influx_handler = influx_db_handler
        self.__server = server
        self.__scheduler = None
        # Combined value-callbacks: handle -> {criteria, callback, property_handles}.
        # See add_callback.
        self.__condition_callbacks: dict[int, dict] = {}
        self.__condition_next_handle: int = 0
        self.__load_data_properties()
        self.__temperature_updated = False
        # HVAC rate limit: 5 commands per 5-minute window, shared by climate
        # toggles and temperature pushes. Whichever command opens the window
        # arms its one reset job (__reset_scheduled), which zeroes the counter
        # and the flag when it fires (see __rate_limit_reserve).
        self.__requests_used = 0
        self.__reset_scheduled = False
        self.__rate_limit_lock = asyncio.Lock()
        self.__access_token = access_token

        # Reset volatile fields to their sleep defaults whenever the vehicle goes
        # offline. Wired through the general value-callback mechanism rather than
        # an inline hook in __update: VehicleOnline transitioning to False trips
        # __on_sleep. Guarded so a config without VehicleOnline still starts.
        if "VehicleOnline" in self.__data:
            self.add_callback({"VehicleOnline": False}, self.__on_sleep)

    def __load_data_properties(self) -> None:
        for data_property_id, prop_cfg in self.__config.tesla_data.items():
            self.__data[data_property_id] = VehicleDataProperty(
                data_id=data_property_id,
                stream_id=prop_cfg["stream_id"],
                category=prop_cfg["category"],
                vehicle=self,
                unit=prop_cfg["unit"],
                formula=prop_cfg["formula"],
                log=prop_cfg["log"],
                sleep_default=prop_cfg.get("sleep_default"),
                line_mode=prop_cfg.get("line_mode"),
                zero_based=prop_cfg.get("zero_based", False),
            )
        logger.debug("Loaded %d vehicle data properties", len(self.__data))

    async def init_async_dependent(self) -> None:
        self.__scheduler = AsyncIOScheduler(timezone=self.__timezone)
        self.__scheduler.start()
        logger.info(
            "Vehicle async dependencies initialized, scheduler started (tz=%s)",
            self.__config.timezone,
        )
        timezone_name = self.__config.timezone
        calculated_data_property_config = self.__config.calculated_tesla_data
        for data_property_id, config in calculated_data_property_config.items():
            if config["source_data_property_id"] not in self.__calculated_data_ids:
                self.__calculated_data_ids[config["source_data_property_id"]] = []
            self.__data[data_property_id] = CalculatedVehicleDataProperty(
                data_id=data_property_id,
                stream_id=config["stream_id"],
                category=config["category"],
                vehicle=self,
                unit=config["unit"],
                formula=config["formula"],
                log=False,
                calculation_formula=config["calculation_formula"],
                period=config["period"],
                source_data_id=config["source_data_property_id"],
            )
            self.__calculated_data_ids[config["source_data_property_id"]].append(
                self.__data[data_property_id]
            )
            await self.__data[data_property_id].init_schedulers(
                self.__scheduler,
                timezone=timezone_name,
            )
            await self.__data[data_property_id].update_calculate_value()

        self.__scheduler.add_job(
            func=self.__snapshot_logged_properties,
            trigger=CronTrigger(hour=0, minute=0, timezone=self.__timezone),
        )
        logger.info("Scheduled midnight snapshot for logged data properties")

    async def __snapshot_logged_properties(self) -> None:
        """
        Writes the current value of every logged data property to InfluxDB
        with the current timestamp.  Runs daily at 00:00 in the configured
        timezone so the first-of-day / first-of-month baseline queries used
        by CalculatedVehicleDataProperty always find a record; without one
        they return None and the baseline falls back to the live value.
        """
        # Stamp explicitly in UTC: InfluxDB stores absolute UTC moments, and
        # the configured `timeZone` is only used at query time / for cron
        # boundaries — never to shift the stored value.
        now_ms = int(datetime.now(timezone.utc).timestamp() * 1000)
        points = []
        for data_property in self.__data.values():
            if not await data_property.get_logging():
                continue
            point = await data_property.get_snapshot_point(now_ms)
            if point is not None:
                points.append(point)

        if not points:
            logger.debug("Midnight snapshot: no logged properties with values to write")
            return

        try:
            await self.__influx_handler.write_tesla_data(points)
            logger.info("Midnight snapshot: wrote %d points", len(points))
        except Exception as e:
            logger.error("Midnight snapshot write failed: %s", e)

    def on_telemetry_event(self, data) -> None:
        asyncio.create_task(coro=self.__update(data=data))

    async def __update(self, data) -> None:
        # Some stream frames (connectivity/keepalive) arrive without a "vin"
        # key; .get avoids a KeyError that would crash this task — the
        # exception is otherwise swallowed as an un-retrieved task result.
        if data.get("vin") != self.__vin:
            if "vin" not in data:
                logger.debug(
                    "Stream frame without vin ignored: keys=%s", list(data.keys())
                )
            return

        if "timestamp" not in data:
            return
        timestamp = data["timestamp"]

        if "data" not in data:
            if "state" in data:
                # Raw state is one of online / offline / asleep (teslemetry
                # State enum). In practice the car reports a sleeping vehicle as
                # "offline" and never emits "asleep". Updating VehicleOnline to
                # False trips the sleep-default reset via the value-callback
                # registered in __init__ (see __on_sleep). Teslemetry repeats
                # the state about every 90 s; only a change is written and
                # broadcast, so the timestamp stays the transition's — a
                # display's Tesla.asleepSince. Telemetry arriving while offline
                # does not mean awake: a stream reconnect replays the cached
                # values, and the car can send fresh data minutes before
                # Teslemetry says online.
                state = data["state"]
                logger.info("Vehicle state event: state=%s", state)
                online = state == "online"
                vehicle_online = self.__data["VehicleOnline"]
                async with self.__async_lock:
                    if await vehicle_online.get_value() != online:
                        await vehicle_online.update(value=online, timestamp=timestamp)
                        await self.stream_data_property(vehicle_online)
            return

        async with self.__async_lock:
            vehicle_data = _with_doors(data["data"])
            update_tasks = []
            stream_tasks = []
            log = []
            for data_property_id, value in vehicle_data.items():
                if data_property_id not in self.__data:
                    continue

                logger.debug("Telemetry update: %s = %s", data_property_id, value)

                data_property = self.__data[data_property_id]

                update_task = asyncio.create_task(
                    coro=data_property.update(value=value, timestamp=timestamp)
                )
                update_tasks.append(update_task)

                stream_task = asyncio.create_task(coro=data_property.get_stream_data())
                stream_tasks.append(stream_task)

                if await data_property.get_logging():
                    log.append(data_property)

                if data_property_id in self.__calculated_data_ids.keys():
                    for data_property in self.__calculated_data_ids[data_property_id]:
                        update_task = asyncio.create_task(
                            coro=data_property.update(value=value, timestamp=timestamp)
                        )
                        update_tasks.append(update_task)

                        stream_task = asyncio.create_task(
                            coro=data_property.get_stream_data()
                        )
                        stream_tasks.append(stream_task)

                        if await data_property.get_logging():
                            log.append(data_property)

            await asyncio.gather(*update_tasks)

            logging_tasks = []
            for data_property in log:
                update_task = asyncio.create_task(
                    coro=data_property.get_influxdb_point()
                )
                logging_tasks.append(update_task)
            log_points = await asyncio.gather(*logging_tasks)

            # Telemetry logging is a side concern — a failing InfluxDB write
            # must not prevent the frontend broadcast below.
            try:
                await self.__influx_handler.write_tesla_data(log_points)
            except Exception as e:
                logger.error("Failed to write telemetry to InfluxDB: %s", e)

            stream_data = await asyncio.gather(*stream_tasks)

            framed = _stream_batch(stream_data)
            if framed:
                await self.__server.broadcast(framed)

    def add_property(self, data_property_id: str, data_property: VehicleDataProperty) -> None:
        '''
        Adds a field the backend works out itself (the predicted range) beside the
        car's own: a new client gets it, and it is logged and graphed as they are.
        Arguments:
            data_property_id (str): Its id, not one of config.json's.
            data_property (VehicleDataProperty): The field, set with publish().
        '''
        self.__data[data_property_id] = data_property

    async def publish(self, data_property_id: str, value, timestamp: int) -> None:
        '''
        Sets a field added with add_property, logs it when it is a logged one and
        sends it to every client.
        Arguments:
            data_property_id (str): The field.
            value: Its new value.
            timestamp (int): When the value held, epoch-ms UTC.
        '''
        data_property = await self.get_data_property(data_property_id)
        await data_property.update(value=value, timestamp=timestamp)
        if await data_property.get_logging():
            try:
                await self.__influx_handler.write_tesla_data([await data_property.get_influxdb_point()])
            except Exception as e:
                logger.error("Failed to write %s to InfluxDB: %s", data_property_id, e)
        await self.stream_data_property(data_property)

    async def stream_data_property(self, data_property: VehicleDataProperty) -> None:
        stream_data = await data_property.get_stream_data()
        if stream_data is not None:
            await self.__server.broadcast(
                protocol.frame(protocol.MSG_STREAM, stream_data)
            )

    async def __apply_sleep_defaults(self, timestamp) -> None:
        '''
        Forces every property that defines a sleep_default to its asleep value
        (clearing any pending value-lock) and broadcasts the ones that actually
        changed.  Runs from __on_sleep, once per online→offline transition (the
        VehicleOnline value-callback is edge-triggered): the Teslemetry stream
        stops sending on sleep, so without this volatile fields (speed, gear,
        HVAC, charging power) stay frozen at their last live reading.
        Properties already at their default report no change and are not
        re-broadcast.  Logged fields are NOT written to InfluxDB here by design
        — the reset is display-only and must not fabricate history points.
        Arguments:
            timestamp: Epoch milliseconds of the state (sleep) event.
        '''
        async with self.__async_lock:
            properties = list(self.__data.values())
        changed = [p for p in properties if await p.apply_sleep_default(timestamp)]
        if not changed:
            return
        stream_data = await asyncio.gather(*(p.get_stream_data() for p in changed))
        framed = _stream_batch(stream_data)
        if framed:
            await self.__server.broadcast(framed)
        logger.info("Applied sleep defaults to %d field(s) on sleep", len(changed))

    def add_callback(self, criteria: dict, callback) -> int:
        '''
        Registers a callback fired when EVERY property in `criteria` simultaneously
        holds its target value. `criteria` maps data-property id -> target value;
        use `VehicleDataProperty.ANY` as a target to mean "this property has any
        value" (i.e. re-evaluate whenever it changes).
        Built on the per-property edge-triggered callbacks: the combined callback
        fires whenever a member property reaches its target and, at that instant,
        all members are at their targets. Synchronous so it can be wired during
        construction. The callback runs as an independent task and is invoked as
        `callback(matches)`, where `matches` is a list of `(data_id, value, when)`
        tuples (one per criterion); it may be a coroutine function (it is awaited).
        Arguments:
            criteria (dict): {data_property_id: target_value, ...}.
            callback: Callable(list) -> None | awaitable.
        Returns:
            int: A handle to pass to remove_callback.
        '''
        for property_id in criteria:
            if property_id not in self.__data:
                raise ValueError(f"Unknown data property in criteria: {property_id}")
        handle = self.__condition_next_handle
        self.__condition_next_handle += 1
        property_handles = {}
        for property_id, target_value in criteria.items():
            property_handles[property_id] = self.__data[property_id].add_callback(
                target_value,
                lambda data_id, value, when, h=handle: self.__on_condition_member(h),
            )
        self.__condition_callbacks[handle] = {
            "criteria": criteria,
            "callback": callback,
            "property_handles": property_handles,
        }
        return handle

    def remove_callback(self, handle: int) -> None:
        '''
        Unregisters a combined callback added with add_callback, including the
        per-property callbacks it created. No-op if the handle is unknown.
        Arguments:
            handle (int): The value returned by add_callback.
        '''
        condition = self.__condition_callbacks.pop(handle, None)
        if condition is None:
            return
        for property_id, property_handle in condition["property_handles"].items():
            self.__data[property_id].remove_callback(property_handle)

    async def __on_condition_member(self, handle: int) -> None:
        '''
        Re-evaluates a combined-callback condition after one of its member
        properties reached its target, firing the user callback only when ALL
        members currently hold their target values.
        Arguments:
            handle (int): The condition whose member property just changed.
        '''
        condition = self.__condition_callbacks.get(handle)
        if condition is None:
            return
        matches = []
        for property_id, target_value in condition["criteria"].items():
            info = await self.__data[property_id].get_as_dict()
            if (
                target_value is not VehicleDataProperty.ANY
                and info["value"] != target_value
            ):
                return  # Not all members satisfied — do not fire.
            ts = info["timestamp"]
            when = (
                datetime.fromtimestamp(ts / 1000, tz=self.__timezone)
                if ts is not None
                else None
            )
            matches.append((property_id, info["value"], when))
        # A failing callback must never break the telemetry update path.
        try:
            result = condition["callback"](matches)
            if inspect.isawaitable(result):
                await result
        except Exception as e:
            logger.error(
                "Vehicle callback (handle=%s) raised: %s: %s",
                handle, type(e).__name__, e,
            )

    async def __on_sleep(self, matches) -> None:
        '''
        Sleep-default callback: fired when VehicleOnline becomes False. Derives
        the sleep timestamp from the match and resets every field that defines a
        sleep_default.
        Arguments:
            matches (list): [(data_id, value, when)] for the criteria — here just
                the VehicleOnline entry.
        '''
        when = matches[0][2] if matches else None
        if when is not None:
            timestamp = int(when.timestamp() * 1000)
        else:
            timestamp = int(datetime.now(timezone.utc).timestamp() * 1000)
        await self.__apply_sleep_defaults(timestamp)

    async def stream_everything(self, client) -> None:
        """
        Sends the full current state of every telemetry property to a
        single freshly connected client.  Properties without a value yet
        return None from get_stream_data() and are skipped automatically.
        Arguments:
            client: StreamWriter for the new connection.
        """
        async with self.__async_lock:
            properties = list(self.__data.values())
        stream_data = await asyncio.gather(*(p.get_stream_data() for p in properties))
        framed = _stream_batch(stream_data)
        if framed:
            await self.__server.send_to(client, framed)

    async def get_vin(self) -> str:
        async with self.__async_lock:
            return self.__vin

    async def is_online(self) -> bool | None:
        '''
        Whether the car is awake, from the synthesized VehicleOnline field; None
        when no state event has arrived yet (or the config has no such field).
        '''
        prop = self.__data.get("VehicleOnline")
        if prop is None:
            return None
        value = await prop.get_value()
        return None if value is None else bool(value)

    @property
    def vin(self) -> str:
        return self.__vin

    @property
    def zone_info(self):
        '''Configured timezone as a ZoneInfo, used to build local datetimes.'''
        return self.__timezone

    async def get_data_property(self, id: str) -> VehicleDataProperty:
        async with self.__async_lock:
            return self.__data[id]

    async def get_first_data_this_month(self, data_property_id: str) -> None:
        return await self.__influx_handler.read_first_value_month(data_property_id)

    async def get_first_data_today(self, data_property_id: str) -> None:
        return await self.__influx_handler.read_first_value_day(data_property_id)

    async def get_graphable_properties(self) -> list:
        '''
        Returns the metadata for every property that can be drawn on the History
        graph: those that are logged to InfluxDB and whose value is numeric
        (value_type "value_float").  Enums, bools, strings and the Location dict
        are excluded, as are the calculated properties (they are not logged, so
        they have no stored history).  Sorted by category then id for a stable
        dropdown order.
        Note: value_type is inferred lazily on a property's first telemetry
        update, so a logged numeric field that has not streamed since startup is
        omitted until it next updates — the frontend re-requests this list each
        time the view is opened, so it fills in as the session runs.
        Returns:
            list[dict]: [{"id", "unit", "category", "line_mode", "zero_based"}, ...].
        '''
        async with self.__async_lock:
            properties = list(self.__data.values())
        result = []
        for data_property in properties:
            if not await data_property.get_logging():
                continue
            if await data_property.get_value_type() != "value_float":
                continue
            result.append({
                "id": await data_property.get_id(),
                "unit": await data_property.get_unit(),
                "category": await data_property.get_category(),
                "line_mode": (await data_property.get_line_mode()) or "step",
                "zero_based": await data_property.get_zero_based(),
            })
        result.sort(key=lambda entry: (entry["category"] or "", entry["id"]))
        return result

    async def get_data_history(
        self,
        data_property_id: str,
        time_start: str,
        time_end: str,
    ):
        return await self.__influx_handler.read_tesla_data_property(
            data_property_id, time_start, time_end
        )

    async def get_value_before(self, data_property_id: str, stop_time: str):
        '''
        Returns the last stored value of a property strictly before stop_time, or
        None. Used by the History path to draw a flat held line for a window that
        logged nothing (a constant value). Vehicle owns Influx access, so the
        handler reaches it through here rather than the InfluxDBHandler directly.
        Arguments:
            data_property_id (str): The property id to look up.
            stop_time (str): Flux range stop (code-generated RFC3339).
        '''
        return await self.__influx_handler.read_last_value_before(
            data_property_id, stop_time
        )

    async def __rate_limit_reserve(self) -> bool:
        '''
        Atomically checks the rate-limit window and, if a slot is available,
        reserves it (increments the counter and arms the cooldown reset job
        if it isn't already armed).  Returns True on reserve, False if the
        window is full.  The caller MUST refund the slot via
        __rate_limit_refund() if the subsequent API call does not succeed,
        otherwise a transient network error would burn rate-limit budget.

        The flag-guarded scheduling makes the reset order-independent:
        regardless of which command (switch / temperature) opens the window,
        exactly one reset is scheduled per cooldown.
        '''
        async with self.__rate_limit_lock:
            if self.__requests_used > 4:
                logger.warning(
                    "Climate control rate limited: %d requests used",
                    self.__requests_used,
                )
                return False
            self.__requests_used += 1
            if not self.__reset_scheduled:
                self.__scheduler.add_job(
                    func=self.__reset_requests,
                    trigger="date",
                    run_date=datetime.now(self.__timezone) + timedelta(minutes=5),
                )
                self.__reset_scheduled = True
                logger.debug(
                    "Rate-limit cooldown armed: 5 minutes from %s",
                    datetime.now(self.__timezone).isoformat(),
                )
            return True

    async def __rate_limit_refund(self) -> None:
        '''
        Refunds a slot reserved by __rate_limit_reserve when the API call
        does not succeed.  The reset job remains armed; it will fire and
        clear the counter regardless.
        '''
        async with self.__rate_limit_lock:
            if self.__requests_used > 0:
                self.__requests_used -= 1

    async def __reset_requests(self) -> None:
        async with self.__rate_limit_lock:
            self.__requests_used = 0
            self.__reset_scheduled = False
        logger.debug("Rate-limit counter reset")

    async def __send_command(self, command: str, body: dict | None = None) -> bool:
        '''
        Sends one command to the car through Teslemetry, which wakes a sleeping car
        for it.  Returns whether the car accepted it, False too for a network error
        or a timeout: neither may escape, or the caller would leave what it shows for
        a command in flight standing for ever.
        Arguments:
            command (str): The path under the car's URL, e.g. "command/door_lock".
            body (dict | None): The command's JSON body, for one that takes any.
        '''
        try:
            async with aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=30)) as session:
                async with session.post(
                    url=f"https://api.teslemetry.com/api/1/vehicles/{self.__vin}/{command}",
                    headers={"Authorization": f"Bearer {self.__access_token}"},
                    json=body,
                ) as response:
                    if response.status != 200:
                        logger.error("Command %s failed: status %d", command, response.status)
                        return False
                    # Teslemetry proxies the Tesla Fleet API: a 200 carries
                    # {"response": {"result": <bool>, "reason": <str>}} and `result`
                    # is the real success signal — a 200 with result=false is a
                    # rejection. Parse defensively for both wrapped/unwrapped shapes.
                    try:
                        reply = await response.json()
                    except (aiohttp.ContentTypeError, ValueError) as e:
                        logger.error("Command %s response parse failed: %s", command, e)
                        return False
        except (aiohttp.ClientError, asyncio.TimeoutError) as e:
            logger.error("Command %s errored: %s: %s", command, type(e).__name__, e)
            return False
        inner = reply.get("response", reply) if isinstance(reply, dict) else {}
        if isinstance(inner, dict) and inner.get("result", False):
            return True
        reason = inner.get("reason", "unknown") if isinstance(inner, dict) else "unknown"
        logger.error("Command %s rejected by vehicle: %s", command, reason)
        return False

    async def handle_car_command(self, payload: bytes, writer) -> None:
        '''
        Locks, unlocks, opens or closes a part of the car (TESLA_CAR_COMMAND) and
        tells the display that asked whether the car accepted it.  The state shown is
        left to the car's own telemetry: a lid something blocks never shows as shut.
        Arguments:
            payload (bytes): part(1B, protocol.CAR_*) + on(1B), 1 to lock or to open.
            writer (StreamWriter): The connection to answer.
        '''
        command = _CAR_COMMANDS.get(tuple(payload))
        if command is None:
            logger.warning("Unknown car command ignored: %s", payload.hex())
            return
        logger.info("Car command requested: %s %s", command[0], command[1] or "")
        accepted = await self.__send_command(*command)
        if accepted:
            logger.info("Car command accepted: %s", command[0])
        await self.__server.send_to(
            writer, protocol.frame(protocol.TESLA_CAR_COMMAND_DONE, bytes((payload[0], accepted))))

    async def switch_climate_state(self) -> None:
        # Pre-flight check: figure out target operation before reserving a
        # rate-limit slot, so an HVAC field in transient/unknown state does
        # not burn a slot it never spends.
        data_property = await self.get_data_property("HvacPower")
        value = await data_property.get_value()
        logger.debug("HVAC state value: %s", value)

        if value == "HvacPowerStateOn":
            operation = "auto_conditioning_stop"
            target_state = "HvacPowerStateOff"
        elif value == "HvacPowerStateOff":
            operation = "auto_conditioning_start"
            target_state = "HvacPowerStateOn"
        else:
            return

        previous_state = value

        if not await self.__rate_limit_reserve():
            return

        # Show a "Pending" placeholder while the command is in flight. The lock
        # also drops stale Teslemetry frames (common on vehicle wake-up) that
        # would otherwise snap the UI back to the previous state.
        await data_property.lock_value_until(
            "HvacPowerStatePending", target_state, timeout_seconds=300
        )
        await self.stream_data_property(data_property)

        # Push the pending pre-conditioning target to the car FIRST and await it, so
        # the car already has the right setpoint before climate toggles — sending it
        # after auto_conditioning_start leaves the car conditioning to the old
        # target. Only when the user changed it since the last push; the climate
        # command still runs regardless of the temperature result (best-effort).
        if self.__temperature_updated:
            await self.update_temperature()

        logger.info("Climate switch requested: %s", operation)
        # Its timeout resolves a hung request well before the 300 s lock timeout.
        if await self.__send_command(f"command/{operation}"):
            # Command accepted — optimistically show the target state now instead
            # of waiting for telemetry to confirm (which may lag). Keep the lock so
            # stale frames are still dropped until a confirming frame (== target)
            # arrives or the timeout lifts it.
            await data_property.lock_value_until(
                target_state, target_state, timeout_seconds=300
            )
            await self.stream_data_property(data_property)
            logger.info("Climate switch accepted: now %s", target_state)
        else:
            await data_property.clear_value_lock(previous_state)
            await self.stream_data_property(data_property)
            await self.__rate_limit_refund()

    async def update_temperature(self) -> None:
        if not await self.__rate_limit_reserve():
            return

        data_property = await self.get_data_property("HvacLeftTemperatureRequest")
        value = await data_property.get_value()
        logger.info("Temperature update requested: driver=%.1f°C", float(value))

        success = False
        # As with switch_climate_state, a network error/timeout must not escape —
        # it would skip the refund below and strand __temperature_updated set.
        try:
            async with aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=30)) as session:
                async with session.post(
                    url=f"https://api.teslemetry.com/api/1/vehicles/{self.__vin}/command/set_temps",
                    headers={"Authorization": f"Bearer {self.__access_token}"},
                    json={"driver_temp": float(value), "passenger_temp": float(value)},
                ) as response:
                    if response.status == 200:
                        success = True
                    else:
                        logger.error(
                            "Temperature API call failed: status %d", response.status
                        )
        except (aiohttp.ClientError, asyncio.TimeoutError) as e:
            logger.error("Temperature API call errored: %s: %s", type(e).__name__, e)

        if not success:
            await self.__rate_limit_refund()

        self.__temperature_updated = False

    async def minus_temp(self) -> None:
        await self.__step_target_temp(-0.5)

    async def plus_temp(self) -> None:
        await self.__step_target_temp(0.5)

    async def __step_target_temp(self, step: float) -> None:
        '''
        Moves both seats' target temperature by one step, never past 15 or 28 °C,
        and streams it.  Only the local setpoint moves; it reaches the car the next
        time climate is toggled.
        Arguments:
            step (float): +0.5 or -0.5 °C.
        '''
        left = await self.get_data_property("HvacLeftTemperatureRequest")
        right = await self.get_data_property("HvacRightTemperatureRequest")

        value_left = await left.get_value()
        value_left += step

        # Each bound stops only the step towards it, so a setpoint the car reports
        # outside the range can still be stepped back into it.
        if step < 0 and value_left < 15.0:
            logger.warning("Temperature decrease blocked: minimum 15.0°C reached")
            return
        if step > 0 and value_left > 28.0:
            logger.warning("Temperature increase blocked: maximum 28.0°C reached")
            return

        await left.update(value_left, None)
        await right.update(value_left, None)
        await self.stream_data_property(left)
        await self.stream_data_property(right)

        self.__temperature_updated = True
