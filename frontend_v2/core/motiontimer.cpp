#include "motiontimer.hh"

#include <QList>
#include <QPointer>
#include <QTimer>

#include <algorithm>

// The one timer all the MotionTimers that run share.
class MotionClock : public QObject {
public:
    static MotionClock &instance() {
        static MotionClock clock;
        return clock;
    }

    void add(MotionTimer *timer) {
        m_timers.append(timer);
        pace();
    }
    void remove(MotionTimer *timer) {
        m_timers.removeOne(timer);
        pace();
    }
    // At the shortest interval wanted; standing while nothing runs.
    void pace() {
        if (m_timers.isEmpty()) {
            m_timer.stop();
            return;
        }
        const int interval = (*std::min_element(m_timers.cbegin(), m_timers.cend(), [](const auto *a, const auto *b) {
                                 return a->m_interval < b->m_interval;
                             }))->m_interval;
        if (!m_timer.isActive() || m_timer.interval() != interval)
            m_timer.start(interval);
    }

private:
    MotionClock() {
        // A coarse timer may be 5 % late, and unevenly.
        m_timer.setTimerType(Qt::PreciseTimer);
        connect(&m_timer, &QTimer::timeout, this, [this]() {
            // A step may start, stop or delete any of them.
            const QList<QPointer<MotionTimer>> due(m_timers.cbegin(), m_timers.cend());
            for (const QPointer<MotionTimer> &timer : due) {
                if (!timer || !timer->m_running)
                    continue;
                const double ms = double(timer->m_sinceStep.nsecsElapsed()) / 1e6;
                timer->m_sinceStep.start();
                emit timer->step(ms);
            }
        });
    }

    QTimer m_timer;
    QList<MotionTimer *> m_timers;
};

MotionTimer::MotionTimer(QObject *parent) : QObject(parent) {}

MotionTimer::~MotionTimer() {
    if (m_running)
        MotionClock::instance().remove(this);
}

void MotionTimer::setRunning(bool running) {
    if (running == m_running)
        return;
    m_running = running;
    if (m_running) {
        m_sinceStep.start();
        MotionClock::instance().add(this);
    } else {
        MotionClock::instance().remove(this);
    }
    emit runningChanged();
}

void MotionTimer::setInterval(int interval) {
    interval = std::max(1, interval);
    if (interval == m_interval)
        return;
    m_interval = interval;
    if (m_running)
        MotionClock::instance().pace();
    emit intervalChanged();
}
