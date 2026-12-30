#include "carmodel.hh"

#include <QFileInfo>
#include <QStandardPaths>

#include "logger.hh"

namespace {
const Logger logger = Logger::get("car");
}  // namespace

CarModel::CarModel(QObject *parent) : QObject(parent) {
    // The folder scripts/import-car-model.sh writes by default.
    m_folder = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) +
               QStringLiteral("/Tesla-Homedash/car");
    const QString entry = m_folder + QStringLiteral("/Car.qml");

    if (QFileInfo::exists(entry)) {
        m_source = QUrl::fromLocalFile(entry);
        logger.info(QStringLiteral("Car model: %1").arg(entry));
    } else {
        logger.info(QStringLiteral("No car model in %1; the dashboard shows the card without it")
                        .arg(m_folder));
    }

    const QString mask = m_folder + QStringLiteral("/mask/CarMask.qml");
    if (!m_source.isEmpty() && QFileInfo::exists(mask)) {
        m_maskSource = QUrl::fromLocalFile(mask);
        logger.info(QStringLiteral("Car mask: %1").arg(mask));
    }

    const QString charger = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) +
                            QStringLiteral("/Tesla-Homedash/charger/ZappiStation.qml");
    if (QFileInfo::exists(charger)) {
        m_chargerSource = QUrl::fromLocalFile(charger);
        logger.info(QStringLiteral("Home charger model: %1").arg(charger));
    }
}
