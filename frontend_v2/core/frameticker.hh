#ifndef FRONTEND_V2_FRAMETICKER_HH
#define FRONTEND_V2_FRAMETICKER_HH

#include <QAbstractAnimation>

#include <functional>

/**
 * FrameTicker — calls `tick` on every tick of Qt's animation driver while it runs, so per-frame
 * motion steps fall on the frames. A running animation keeps the window rendering every frame
 * (`../CLAUDE.md`, *Motion that keeps running*), so its owner stops it as soon as nothing moves.
 */
class FrameTicker : public QAbstractAnimation {
public:
    FrameTicker(std::function<void()> tick, QObject *parent) : QAbstractAnimation(parent), m_tick(std::move(tick)) {}
    int duration() const override { return -1; }

protected:
    void updateCurrentTime(int) override { m_tick(); }

private:
    std::function<void()> m_tick;
};

#endif  // FRONTEND_V2_FRAMETICKER_HH
