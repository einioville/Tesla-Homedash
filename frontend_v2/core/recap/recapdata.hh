#ifndef FRONTEND_V2_RECAPDATA_HH
#define FRONTEND_V2_RECAPDATA_HH

#include <QByteArray>
#include <QObject>
#include <QVariantMap>

#include <compare>

class ServerClient;

/**
 * RecapData — the Kooste view's month, exposed to QML as the `Recap` singleton. The backend
 * works a month out of its history when asked (backend/src/recap_service/CLAUDE.md), which
 * takes the Pi a few seconds the first time; until the answer is in, `data` is still the
 * month before it and `ready` is false.
 *
 * `year` and `month` are what is asked for and change at once, so the title follows the
 * finger. Which month is going on is the backend's to say, in its time zone: year 0 asks for it.
 */
class RecapData : public QObject {
    Q_OBJECT
    // The month on show or on its way; year 0 before the first answer.
    Q_PROPERTY(int year READ year NOTIFY monthChanged)
    Q_PROPERTY(int month READ month NOTIFY monthChanged)
    Q_PROPERTY(bool hasPrevious READ hasPrevious NOTIFY monthChanged)
    Q_PROPERTY(bool hasNext READ hasNext NOTIFY monthChanged)
    // The last answer's document (recap.py month_recap()); a figure that cannot be known is null.
    Q_PROPERTY(QVariantMap data READ data NOTIFY dataChanged)
    // Whether `data` is of the month on show.
    Q_PROPERTY(bool ready READ ready NOTIFY stateChanged)
    // Whether the last request came back without a month.
    Q_PROPERTY(bool failed READ failed NOTIFY stateChanged)

public:
    explicit RecapData(ServerClient *server, QObject *parent = nullptr);

    int year() const { return m_shown.year; }
    int month() const { return m_shown.month; }
    bool hasPrevious() const { return m_shown.year > 0 && m_shown > m_first; }
    bool hasNext() const { return m_shown.year > 0 && m_shown < m_current; }
    QVariantMap data() const { return m_data; }
    bool ready() const { return m_ready; }
    bool failed() const { return m_failed; }

    // Ask for the month on show anew, the one going on if none or if that is the one on show:
    // it may have turned.
    Q_INVOKABLE void refresh();
    // The month before (-1) or after (1) the one on show, if there is one.
    Q_INVOKABLE void step(int months);

signals:
    void monthChanged();
    void dataChanged();
    void stateChanged();

private:
    struct Month {
        int year = 0;
        int month = 0;
        auto operator<=>(const Month &) const = default;
    };

    void onPacket(quint8 type, const QByteArray &payload);
    void request();
    void setState(bool ready, bool failed);

    ServerClient *m_server;
    Month m_shown;
    Month m_asked;  // as the last request put it, which its reply repeats
    Month m_first;
    Month m_current;
    QVariantMap m_data;
    bool m_ready = false;
    bool m_failed = false;
    bool m_waiting = false;  // for an answer, which a lost connection will not bring
};

#endif  // FRONTEND_V2_RECAPDATA_HH
