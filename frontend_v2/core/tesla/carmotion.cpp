#include "carmotion.hh"

#include "../frameticker.hh"
#include "tesladata.hh"

CarMotion::CarMotion(QObject *parent) : QObject(parent), m_ticker(new FrameTicker([this]() { sample(); }, this)) {}

QObject *CarMotion::source() const {
    return m_source.data();
}

void CarMotion::setSource(QObject *source) {
    auto *tesla = qobject_cast<TeslaData *>(source);
    if (tesla == m_source) {
        return;
    }
    if (CarTrack *old = track()) {
        disconnect(old, &CarTrack::changed, this, &CarMotion::onTrackChanged);
        disconnect(old, &CarTrack::freshChanged, this, &CarMotion::freshChanged);
    }
    m_source = tesla;
    if (CarTrack *now = track()) {
        connect(now, &CarTrack::changed, this, &CarMotion::onTrackChanged);
        connect(now, &CarTrack::freshChanged, this, &CarMotion::freshChanged);
    }
    emit sourceChanged();
    emit freshChanged();
    onTrackChanged();
}

void CarMotion::setLive(bool live) {
    if (live == m_live) {
        return;
    }
    m_live = live;
    emit liveChanged();
    if (m_live) {
        onTrackChanged();
    } else {
        m_ticker->stop();
    }
}

bool CarMotion::fresh() const {
    const CarTrack *carTrack = track();
    return carTrack && carTrack->fresh();
}

CarTrack *CarMotion::track() const {
    return m_source ? m_source->track() : nullptr;
}

void CarMotion::onTrackChanged() {
    sample();
    CarTrack *carTrack = track();
    if (m_live && carTrack && carTrack->moving()
        && m_ticker->state() != QAbstractAnimation::Running) {
        m_ticker->start();
    }
}

void CarMotion::sample() {
    CarTrack *carTrack = track();
    if (!carTrack) {
        return;
    }
    const CarTrack::State state = carTrack->advance(carTrack->now());
    const CarTrack::State was = m_state;
    m_state = state;
    if (state.valid != was.valid) {
        emit validChanged();
    }
    if (state.latitude != was.latitude || state.longitude != was.longitude) {
        emit positionChanged();
    }
    if (state.heading != was.heading) {
        emit headingChanged();
    }
    if (!carTrack->moving() && m_ticker->state() == QAbstractAnimation::Running) {
        m_ticker->stop();
    }
}
