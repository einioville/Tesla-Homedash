#ifndef FRONTEND_V2_CARMODEL_HH
#define FRONTEND_V2_CARMODEL_HH

#include <QObject>
#include <QString>
#include <QUrl>

/**
 * CarModel — where the dashboard's 3D car comes from.
 *
 * Registered with the QML engine as the singleton `CarModel`.
 *
 * The model is bought and under copyright, so it is in neither git nor the binary:
 * scripts/import-car-model.sh converts it with balsam into a FIXED folder,
 * `<GenericConfigLocation>/Tesla-Homedash/car` (~/.config/Tesla-Homedash/car), beside
 * frontend_config.json, and the car card loads `Car.qml` from there
 * (items/car/CLAUDE.md). Looked for once at startup, so an import shows at the next
 * start: QML caches a loaded component by its URL, and the meshes are cached by path.
 *
 * Beside Car.qml the import leaves `mask/CarMask.qml`, the car's surface alone, which hides what is
 * drawn over the car behind its parts (items/car/CLAUDE.md, *Nasu on the floor*).
 *
 * The home charger shown beside the car at home is the maintainer's own model too, in
 * `<GenericConfigLocation>/Tesla-Homedash/charger` beside the car's folder: its
 * `ZappiStation.qml`, looked for the same way.
 */
class CarModel : public QObject {
    Q_OBJECT
    // Shown on the card while no model is installed.
    Q_PROPERTY(QString folder READ folder CONSTANT)
    // Car.qml in the folder; empty when there is none.
    Q_PROPERTY(QUrl source READ source CONSTANT)
    // The mask's CarMask.qml; empty when the import left none.
    Q_PROPERTY(QUrl maskSource READ maskSource CONSTANT)
    // The charger's ZappiStation.qml; empty when there is none, and the card shows no charger.
    Q_PROPERTY(QUrl chargerSource READ chargerSource CONSTANT)

public:
    explicit CarModel(QObject *parent = nullptr);

    QString folder() const { return m_folder; }
    QUrl source() const { return m_source; }
    QUrl maskSource() const { return m_maskSource; }
    QUrl chargerSource() const { return m_chargerSource; }

private:
    QString m_folder;
    QUrl m_source;
    QUrl m_maskSource;
    QUrl m_chargerSource;
};

#endif  // FRONTEND_V2_CARMODEL_HH
