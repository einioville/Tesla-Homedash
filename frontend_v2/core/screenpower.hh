#ifndef FRONTEND_V2_SCREENPOWER_HH
#define FRONTEND_V2_SCREENPOWER_HH

#include <QByteArray>
#include <QElapsedTimer>
#include <QObject>
#include <QTimer>

class QEvent;
class QWindow;
class ServerClient;

/**
 * ScreenPower — decides WHEN the panel should sleep, and asks the backend to do it.
 *
 * A step BEYOND the screensaver, and deliberately layered on top of it: the
 * screensaver keeps the backlight on to show photos, this cuts it. A typical
 * setup is screensaver at 30 min, display off at 60.
 *
 * The split matters. This process is the only one that sees touch input, so the
 * inactivity countdown belongs here — but the actual switching is a SYSTEM call
 * (wlopm on the Pi's Wayland session) and system calls belong to the backend. So
 * this class owns a timer and sends DISPLAY_SET_POWER; backend/src/display_service
 * owns the process spawn. Nothing here shells out.
 *
 * `off` and `available` are reported BY the backend (DISPLAY_POWER_STATE), never
 * assumed here: a host with no wlopm answers available=false, and the toggle then
 * has nothing to drive. While disconnected no request can be sent, so the panel
 * simply stays as it is.
 *
 * Activity comes from IdleWatcher::activity(), so both timeouts share one
 * definition of "the user is here".
 *
 * A dark panel passes no input on (#95): the tap that wakes it must not also press
 * the control under the finger, and a pointer handler there would still see a press
 * that an overlay's MouseArea had accepted. So this filters the window's own input
 * and swallows each stroke that begins while the panel is reported off, to its end.
 * Qt runs the application's filters before an object's own, so IdleWatcher has
 * seen the tap — the wake — before it is dropped here.
 *
 * Waking drops the panel's output and brings it back about a second later, and the
 * compositor forgets the dropped one after 5 s. A GUI thread held up for longer by
 * the first frame's shaders then binds an output that is gone, a protocol error that
 * ends the application. So `settled` holds the views back (Main.qml) from the panel
 * going dark until its output has held still.
 *
 * Registered with the QML engine as the singleton `Display` (see main.cpp).
 * Not named `Screen`: QtQuick already attaches a `Screen` type to every Item.
 */
class ScreenPower : public QObject {
    Q_OBJECT
    // Whether the timeout is armed at all. Pushed from Main.qml by a Binding, so
    // the Options view toggles it live.
    Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY enabledChanged)
    // Inactivity before the panel powers down. Floored at 30 s so a mistyped
    // value cannot make the screen unusable.
    Q_PROPERTY(int timeoutMs READ timeoutMs WRITE setTimeoutMs NOTIFY timeoutMsChanged)
    // Backend-reported: true while the panel is powered down.
    Q_PROPERTY(bool off READ off NOTIFY stateChanged)
    // Backend-reported: false when the host has no wlopm, so the feature is inert
    // however the setting is set.
    Q_PROPERTY(bool available READ available NOTIFY stateChanged)
    // Backend-reported: why the panel is not doing what was asked — one of
    // protocol::DISPLAY_FAULT_* (0 none, 1 wlopm refused, 2 output lost after a
    // wake). The Options view explains it; OUTPUT_LOST also stops power-offs.
    Q_PROPERTY(int fault READ fault NOTIFY stateChanged)
    // False from the panel going dark until it is lit and its output has held
    // still: the time in which nothing heavy may be drawn.
    Q_PROPERTY(bool settled READ settled NOTIFY settledChanged)

public:
    explicit ScreenPower(QObject *parent = nullptr);

    bool enabled() const { return m_enabled; }
    int timeoutMs() const { return m_timeoutMs; }
    bool off() const { return m_off; }
    bool available() const { return m_available; }
    int fault() const { return m_fault; }
    bool settled() const { return m_settled; }

    void setEnabled(bool enabled);
    void setTimeoutMs(int timeoutMs);

    // Wires the DISPLAY_* traffic once the socket exists. Called from main.cpp
    // after ServerClient is constructed, for the same reason Settings defers its
    // own wiring: this object is built before the socket is.
    void attachServer(ServerClient *client);

    // Swallows the window's input while the panel is dark. Called once the
    // window exists.
    void guardInput(QWindow *window);

public slots:
    // Restarts the countdown, and asks for the panel back if it is asleep.
    // Connected to IdleWatcher::activity() in main.cpp.
    void onActivity();

    // Wakes the panel now, ignoring the countdown (which is restarted either
    // way). Exposed for testing from QML.
    Q_INVOKABLE void wake();

signals:
    void enabledChanged();
    void timeoutMsChanged();
    void stateChanged();
    void settledChanged();

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    // Where the stroke under way began: a press, a touch or a pen, from its
    // first contact to its last release.
    enum class Stroke { None, Lit, Dark };

    // Off as the backend last reported it, and only while it is there to ask:
    // across a lost connection that is the word of a backend that may since have
    // lit the panel at its start, and a lit panel swallowing every touch could not
    // even be logged in to again.
    bool dark() const;
    void onTimeout();
    void request(bool off);
    void onPacket(quint8 type, const QByteArray &payload);
    void onScreensChanged();
    void setSettled(bool settled);
    // Unsettled for `ms` more, or for what is left of a longer wait under way.
    void settleIn(int ms);

    QTimer m_timer;
    QTimer m_settleTimer;
    // When onActivity() last asked for the panel back. Activity arrives per input
    // event (every touch move), so while a wake is failing — wlopm blocked by a
    // VNC server, say — an unthrottled retry would spawn a process per event.
    QElapsedTimer m_lastWake;
    // A stroke that began dark is swallowed to its end, though the panel lights
    // under the finger; one that began lit is never cut off.
    Stroke m_stroke = Stroke::None;
    ServerClient *m_server = nullptr;
    int m_timeoutMs = 60 * 60 * 1000;
    bool m_enabled = false;
    bool m_off = false;
    bool m_available = false;
    int m_fault = 0;
    bool m_settled = true;
};

#endif  // FRONTEND_V2_SCREENPOWER_HH
