'''
What a history read's (count, timestamps_ms, values) result is turned into: reductions
shared by the trip and charging summaries, each NaN when the series is missing or empty,
so a partial-data trip or session still yields a well-formed record; and Series, a field
read as the value held at a moment.
'''
import math

import numpy as np


def series_values(result):
    '''
    Extracts the values array from a read result, or None if it is empty/missing.
    Arguments:
        result (tuple | None): The (count, timestamps, values) triple or None.
    '''
    if result is None:
        return None
    count, _timestamps, values = result
    if count == 0 or len(values) == 0:
        return None
    return values


def delta(result) -> float:
    '''
    Last minus first value of a series (a lifetime-counter delta), or NaN.
    Arguments:
        result (tuple | None): The (count, timestamps, values) triple or None.
    '''
    values = series_values(result)
    if values is None:
        return float("nan")
    return float(values[-1] - values[0])


def first(result) -> float:
    '''
    First value of a series, or NaN.
    Arguments:
        result (tuple | None): The (count, timestamps, values) triple or None.
    '''
    values = series_values(result)
    return float(values[0]) if values is not None else float("nan")


def last(result) -> float:
    '''
    Last value of a series, or NaN.
    Arguments:
        result (tuple | None): The (count, timestamps, values) triple or None.
    '''
    values = series_values(result)
    return float(values[-1]) if values is not None else float("nan")


def positive_increment(values) -> float:
    '''
    Sum of an accumulator's positive steps — the energy it delivered, robust to a
    value carried into the window or a reset inside it (a plain in-window max
    over-counts both).  NaN with fewer than two samples: nothing to difference.
    Arguments:
        values (ndarray | None): The accumulator's samples, ascending by time.
    '''
    if values is None or len(values) < 2:
        return float("nan")
    return float(np.clip(np.diff(values), 0.0, None).sum())


class Series:
    '''
    One logged numeric field, read as the value held at a moment.
    Arguments:
        times (np.ndarray): Epoch-ms, ascending.
        values (np.ndarray): The value at each.
    '''

    def __init__(self, times: np.ndarray, values: np.ndarray):
        self.__times = times
        self.__values = values

    def __len__(self) -> int:
        '''How many readings there are.'''
        return len(self.__times)

    def held(self, at_ms: int) -> float:
        '''
        The last value at or before a moment, NaN when there is none.
        Arguments:
            at_ms (int): The moment, epoch-ms.
        '''
        index = np.searchsorted(self.__times, at_ms, side="right") - 1
        return float(self.__values[index]) if index >= 0 else math.nan

    def first_time(self, start_ms: int, end_ms: int) -> int:
        '''
        The time of the first reading inside a window, or its start when it has none.
        Arguments:
            start_ms (int): Window start, epoch-ms.
            end_ms (int): Window end, epoch-ms.
        '''
        index = np.searchsorted(self.__times, start_ms)
        if index < len(self.__times) and self.__times[index] <= end_ms:
            return int(self.__times[index])
        return start_ms
