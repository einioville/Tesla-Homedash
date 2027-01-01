#ifndef FRONTEND_V2_MOTIONTIMER_HH
#define FRONTEND_V2_MOTIONTIMER_HH

#include <QElapsedTimer>
#include <QObject>

/**
 * MotionTimer — steps motion that goes on for minutes (QML `MotionTimer`), where an Animation
 * would redraw the window at every vsync (`../CLAUDE.md`, *Motion that keeps running*).
 *
 * Load-bearing:
 *  - **All that run step together**, on one timer at the pace of the shortest `interval` among
 *    them. Each step redraws the whole window, so on timers of their own rain, a
 *    charge's chevrons and the backdrop's drift, 20 a second each, would redraw it 60 times a
 *    second between them; stepped together, 20.
 *  - **So a step comes at least every `interval`, not exactly**: what moves goes by the
 *    milliseconds `step` gives, never by a fixed amount a step.
 */
class MotionTimer : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool running READ running WRITE setRunning NOTIFY runningChanged)
    // Milliseconds, the longest wanted between two steps.
    Q_PROPERTY(int interval READ interval WRITE setInterval NOTIFY intervalChanged)

public:
    explicit MotionTimer(QObject *parent = nullptr);
    ~MotionTimer() override;

    bool running() const { return m_running; }
    void setRunning(bool running);
    int interval() const { return m_interval; }
    void setInterval(int interval);

signals:
    void runningChanged();
    void intervalChanged();
    // Milliseconds since the last step, or since it was started.
    void step(double ms);

private:
    friend class MotionClock;

    bool m_running = false;
    int m_interval = 50;
    QElapsedTimer m_sinceStep;
};

#endif  // FRONTEND_V2_MOTIONTIMER_HH
