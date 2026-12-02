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
 */
class CarModel : public QObject {
    Q_OBJECT
    // Shown on the card while no model is installed.
    Q_PROPERTY(QString folder READ folder CONSTANT)
    // Car.qml in the folder; empty when there is none.
    Q_PROPERTY(QUrl source READ source CONSTANT)

public:
    explicit CarModel(QObject *parent = nullptr);

    QString folder() const { return m_folder; }
    QUrl source() const { return m_source; }

private:
    QString m_folder;
    QUrl m_source;
};

#endif  // FRONTEND_V2_CARMODEL_HH
