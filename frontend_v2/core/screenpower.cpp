#include "screenpower.hh"

#include <QGuiApplication>
#include <QMouseEvent>
#include <QWindow>

#include "logger.hh"
#include "protocol.hh"
#include "serverclient.hh"

namespace {
const Logger logger = Logger::get("display");

// Never let the panel sleep faster than this, whatever the setting says.
constexpr int kMinTimeoutMs = 30 * 1000;

// Spacing between activity-driven wake requests while the panel is reported off.
// A wake that works is answered in milliseconds and ends the retries, so this
// only ever bites while waking keeps failing.
constexpr int kWakeRetryMs = 2000;

// How long a lit panel is given to drop its output, which the reference Pi's does
// 1.3 s after every wake, and how long the output must then hold still.
constexpr int kOutputDropMs = 2000;
constexpr int kOutputStillMs = 1000;

// Where a pointer event falls in a stroke: the first contact, the last release,
// or anything else pointed (moves, a wheel, a hover).
enum class Phase { NotPointer, Begin, Other, End };

Phase phaseOf(const QEvent *event) {
    switch (event->type()) {
        case QEvent::MouseButtonPress:
        case QEvent::MouseButtonDblClick: {
            // A mouse stroke begins with its first button and ends with its last.
            const auto *mouse = static_cast<const QMouseEvent *>(event);
            return mouse->buttons() == mouse->button() ? Phase::Begin : Phase::Other;
        }
        case QEvent::TouchBegin:
        case QEvent::TabletPress:
            return Phase::Begin;
        case QEvent::MouseButtonRelease:
            return static_cast<const QMouseEvent *>(event)->buttons() == Qt::NoButton
                       ? Phase::End
                       : Phase::Other;
        case QEvent::TouchEnd:
        case QEvent::TouchCancel:
        case QEvent::TabletRelease:
            return Phase::End;
        case QEvent::MouseMove:
        case QEvent::TouchUpdate:
        case QEvent::TabletMove:
        case QEvent::Wheel:
            return Phase::Other;
        default:
            return Phase::NotPointer;
    }
}
}  // namespace

ScreenPower::ScreenPower(QObject *parent) : QObject(parent) {
    m_timer.setSingleShot(true);
    m_timer.setInterval(m_timeoutMs);
    connect(&m_timer, &QTimer::timeout, this, &ScreenPower::onTimeout);
    m_settleTimer.setSingleShot(true);
    connect(&m_settleTimer, &QTimer::timeout, this, [this] { setSettled(true); });
    connect(qGuiApp, &QGuiApplication::screenAdded, this, &ScreenPower::onScreensChanged);
    connect(qGuiApp, &QGuiApplication::screenRemoved, this, &ScreenPower::onScreensChanged);
}

void ScreenPower::attachServer(ServerClient *client) {
    m_server = client;
    connect(client, &ServerClient::packetReceived, this, &ScreenPower::onPacket);
    // The backend snapshots DISPLAY_POWER_STATE to every new client, so there is
    // nothing to request on connect — `available` simply arrives.
}

void ScreenPower::guardInput(QWindow *window) {
    window->installEventFilter(this);
}

bool ScreenPower::dark() const {
    return m_off && m_server != nullptr && m_server->connected();
}

bool ScreenPower::eventFilter(QObject *watched, QEvent *event) {
    const Phase phase = phaseOf(event);
    if (phase == Phase::NotPointer) {
        return QObject::eventFilter(watched, event);
    }
    // Decided afresh at every first contact, so a release that never came (a
    // drag let go outside the window) cannot pass a dark tap on.
    if (phase == Phase::Begin) {
        m_stroke = dark() ? Stroke::Dark : Stroke::Lit;
    }
    const bool swallow = m_stroke == Stroke::Dark || (m_stroke == Stroke::None && dark());
    if (phase == Phase::End) {
        m_stroke = Stroke::None;
    }
    if (!swallow) {
        return QObject::eventFilter(watched, event);
    }
    // Accepted, so Qt makes no mouse press of a touch nothing took.
    event->accept();
    return true;
}

void ScreenPower::setEnabled(bool enabled) {
    if (enabled == m_enabled) {
        return;
    }
    m_enabled = enabled;
    emit enabledChanged();
    if (m_enabled) {
        m_timer.start(m_timeoutMs);
        logger.info(QStringLiteral("Display power-off armed | timeout=%1 min")
                        .arg(m_timeoutMs / 60000));
    } else {
        m_timer.stop();
        // Turning the feature off with the panel dark would strand it.
        if (m_off) {
            request(false);
        }
        logger.info(QStringLiteral("Display power-off disabled"));
    }
}

void ScreenPower::setTimeoutMs(int timeoutMs) {
    const int clamped = qMax(kMinTimeoutMs, timeoutMs);
    if (clamped == m_timeoutMs) {
        return;
    }
    m_timeoutMs = clamped;
    emit timeoutMsChanged();
    if (m_enabled) {
        m_timer.start(m_timeoutMs);  // apply from now
    }
    logger.info(QStringLiteral("Display power-off timeout set to %1 min").arg(m_timeoutMs / 60000));
}

void ScreenPower::onActivity() {
    if (m_off && (!m_lastWake.isValid() || m_lastWake.hasExpired(kWakeRetryMs))) {
        // The tap that wakes the panel goes no further: eventFilter() swallows it.
        m_lastWake.start();
        request(false);
    }
    // Dark by the word of a backend that is gone: the panel may be lit, and a touch
    // has to bring the views back on it.
    if (!m_settled && !dark() && !m_settleTimer.isActive()) {
        settleIn(kOutputStillMs);
    }
    if (m_enabled) {
        m_timer.start(m_timeoutMs);
    }
}

void ScreenPower::wake() {
    // Deliberate, so not subject to the activity throttle.
    if (m_off) {
        request(false);
    }
    if (m_enabled) {
        m_timer.start(m_timeoutMs);
    }
}

void ScreenPower::onTimeout() {
    if (!m_enabled || m_off) {
        return;
    }
    // The backend refuses this anyway once an output has been lost; skipping it
    // here just saves the round trip every timeout.
    if (m_fault == protocol::DISPLAY_FAULT_OUTPUT_LOST) {
        return;
    }
    request(true);
}

void ScreenPower::request(bool off) {
    // `available` is the backend's answer about the HOST, so a host without wlopm
    // never gets a request at all. Nothing is assumed about the outcome either:
    // m_off changes only when DISPLAY_POWER_STATE says it did.
    if (!m_available || m_server == nullptr || !m_server->connected()) {
        return;
    }
    QByteArray payload(1, static_cast<char>(off ? 0 : 1));
    m_server->sendPacket(protocol::frame(protocol::DISPLAY_SET_POWER, payload));
    logger.info(QStringLiteral("Requested display %1")
                    .arg(off ? QStringLiteral("off") : QStringLiteral("on")));
}

void ScreenPower::onPacket(quint8 type, const QByteArray &payload) {
    if (type != protocol::DISPLAY_POWER_STATE) {
        return;
    }
    if (payload.size() < 2) {
        logger.warning(QStringLiteral("DISPLAY_POWER_STATE: payload too short (%1 bytes)")
                           .arg(payload.size()));
        return;
    }
    const bool available = payload.at(0) != 0;
    // The wire byte is `on` (1 = lit), the opposite sense of m_off. Read as `off`,
    // a lit panel looks dark forever and onActivity() sends a wake request on
    // every single input event (#44).
    const bool off = payload.at(1) == 0;
    // Optional: a two-byte payload reads as no fault.
    const int fault = payload.size() >= 3 ? static_cast<quint8>(payload.at(2))
                                          : protocol::DISPLAY_FAULT_NONE;
    if (available == m_available && off == m_off && fault == m_fault) {
        return;
    }
    if (available != m_available) {
        logger.info(available ? QStringLiteral("Display power control available")
                              : QStringLiteral("Display power control unavailable on the host"));
    }
    if (fault != m_fault && fault != protocol::DISPLAY_FAULT_NONE) {
        logger.warning(QStringLiteral("Display power fault reported by the backend: %1")
                           .arg(fault == protocol::DISPLAY_FAULT_OUTPUT_LOST
                                    ? QStringLiteral("output lost after wake")
                                    : QStringLiteral("power change refused")));
    }
    const bool switched = off != m_off;
    m_available = available;
    m_off = off;
    m_fault = fault;
    if (switched && off) {
        m_settleTimer.stop();
        setSettled(false);
    } else if (switched) {
        settleIn(kOutputDropMs);
    }
    emit stateChanged();
}

void ScreenPower::onScreensChanged() {
    // Only where the panel is switched at all: a monitor plugged into a desktop
    // is no reason to blank the views.
    if (m_available && !dark()) {
        settleIn(kOutputStillMs);
    }
}

void ScreenPower::setSettled(bool settled) {
    if (settled == m_settled) {
        return;
    }
    m_settled = settled;
    emit settledChanged();
}

void ScreenPower::settleIn(int ms) {
    setSettled(false);
    m_settleTimer.start(qMax(ms, m_settleTimer.remainingTime()));
}
