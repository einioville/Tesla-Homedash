#include "softlight.hh"

#include <QQuickWindow>
#include <QRunnable>
#include <QSGImageNode>
#include <QSGTextureProvider>
#include <QVarLengthArray>
#include <qfloat16.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <numbers>

namespace {
constexpr double kCellPx = 16.0;

// A pool's light from its middle to its edge, a fifth of its radius apart and straight between:
// a Gaussian's fall, so it has no edge to see.
constexpr std::array<float, 6> kFall{1.0f, 0.83f, 0.48f, 0.19f, 0.05f, 0.0f};

// At `r` of the radius, within it.
float fall(float r) {
    const float at = r * float(kFall.size() - 1);
    const size_t i = std::min(size_t(at), kFall.size() - 2);
    return kFall[i] + (kFall[i + 1] - kFall[i]) * (at - float(i));
}

double wave(double clock, double period, double shift) {
    return std::sin(2 * std::numbers::pi * clock / period + shift);
}
}  // namespace

class SoftLight::Provider : public QSGTextureProvider {
public:
    QSGTexture *texture() const override { return m_texture; }
    void setTexture(QSGTexture *texture) {
        m_texture = texture;
        emit textureChanged();
    }

private:
    // The node's.
    QSGTexture *m_texture = nullptr;
};

SoftLight::SoftLight(QQuickItem *parent) : QQuickItem(parent) {
    setFlag(ItemHasContents);
}

SoftLight::~SoftLight() {
    releaseResources();
}

void SoftLight::setGlows(const QVariantList &glows) {
    if (glows == m_glows)
        return;
    m_glows = glows;
    m_pools.clear();
    for (const QVariant &entry : glows) {
        const QVariantMap glow = entry.toMap();
        m_pools.append({glow.value(QStringLiteral("tone")).toInt(), glow.value(QStringLiteral("radius")).toDouble(),
                        glow.value(QStringLiteral("home")).toPointF(), glow.value(QStringLiteral("reach")).toPointF(),
                        glow.value(QStringLiteral("periods")).value<QVector3D>(),
                        glow.value(QStringLiteral("phase")).toDouble()});
    }
    polish();
    emit glowsChanged();
}

void SoftLight::setTones(const QVariantList &tones) {
    if (tones == m_tones)
        return;
    m_tones = tones;
    m_colors.clear();
    for (const QVariant &tone : tones)
        m_colors.append(tone.value<QColor>());
    polish();
    emit tonesChanged();
}

void SoftLight::setClock(double clock) {
    if (clock == m_clock)
        return;
    m_clock = clock;
    polish();
    emit clockChanged();
}

void SoftLight::setStrength(double strength) {
    if (strength == m_strength)
        return;
    m_strength = strength;
    polish();
    emit strengthChanged();
}

void SoftLight::setBase(const QColor &base) {
    if (base == m_base)
        return;
    m_base = base;
    polish();
    emit baseChanged();
}

void SoftLight::geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) {
    QQuickItem::geometryChange(newGeometry, oldGeometry);
    if (newGeometry.size() != oldGeometry.size())
        polish();
}

void SoftLight::updatePolish() {
    const int columns = int(std::ceil(width() / kCellPx));
    const int rows = int(std::ceil(height() / kCellPx));
    if (columns < 1 || rows < 1)
        return;
    const QSizeF cell(width() / columns, height() / rows);
    if (m_picture.width() != columns || m_picture.height() != rows)
        m_picture = QImage(columns, rows, QImage::Format_RGBA16FPx4_Premultiplied);

    struct Light {
        float x, y, perRadius, red, green, blue;
    };
    QVarLengthArray<Light, 8> lights;
    for (const Pool &pool : std::as_const(m_pools)) {
        if (pool.tone < 0 || pool.tone >= m_colors.size() || pool.radius <= 0)
            continue;
        const QColor &color = m_colors[pool.tone];
        const double radius = pool.radius * (1 + 0.1 * wave(m_clock, pool.periods.z(), 3 * pool.phase));
        lights.append({float(pool.home.x() + pool.reach.x() * wave(m_clock, pool.periods.x(), pool.phase)),
                       float(pool.home.y() + pool.reach.y() * wave(m_clock, pool.periods.y(), 2 * pool.phase)),
                       float(1 / radius), color.redF(), color.greenF(), color.blueF()});
    }
    const float strength = float(m_strength);
    const float baseAlpha = m_base.alphaF();
    const float baseRed = m_base.redF() * baseAlpha;
    const float baseGreen = m_base.greenF() * baseAlpha;
    const float baseBlue = m_base.blueF() * baseAlpha;
    for (int row = 0; row < rows; ++row) {
        auto *out = reinterpret_cast<qfloat16 *>(m_picture.scanLine(row));
        const float y = float((row + 0.5) * cell.height());
        for (int column = 0; column < columns; ++column, out += 4) {
            const float x = float((column + 0.5) * cell.width());
            float red = baseRed, green = baseGreen, blue = baseBlue, alpha = baseAlpha;
            for (const Light &light : lights) {
                const float dx = (x - light.x) * light.perRadius;
                const float dy = (y - light.y) * light.perRadius;
                const float squared = dx * dx + dy * dy;
                if (squared >= 1)
                    continue;
                const float a = strength * fall(std::sqrt(squared));
                red = light.red * a + red * (1 - a);
                green = light.green * a + green * (1 - a);
                blue = light.blue * a + blue * (1 - a);
                alpha = a + alpha * (1 - a);
            }
            out[0] = qfloat16(red);
            out[1] = qfloat16(green);
            out[2] = qfloat16(blue);
            out[3] = qfloat16(alpha);
        }
    }
    m_fresh = true;
    if (cell != m_cell) {
        m_cell = cell;
        emit cellChanged();
    }
    update();
}

QSGNode *SoftLight::updatePaintNode(QSGNode *oldNode, UpdatePaintNodeData *) {
    auto *node = static_cast<QSGImageNode *>(oldNode);
    if (m_picture.isNull())
        return node;
    if (!node) {
        node = window()->createImageNode();
        node->setOwnsTexture(true);
        node->setFiltering(QSGTexture::Linear);
        m_fresh = true;
    }
    if (m_fresh) {
        m_fresh = false;
        QSGTexture *texture = window()->createTextureFromImage(
            m_picture, m_base.alpha() == 255 ? QQuickWindow::TextureIsOpaque : QQuickWindow::TextureHasAlphaChannel);
        texture->setFiltering(QSGTexture::Linear);
        texture->setHorizontalWrapMode(QSGTexture::ClampToEdge);
        texture->setVerticalWrapMode(QSGTexture::ClampToEdge);
        // Handed out before the node lets the last one go.
        if (m_provider)
            m_provider->setTexture(texture);
        node->setTexture(texture);
    } else if (m_provider && m_provider->texture() != node->texture()) {
        m_provider->setTexture(node->texture());
    }
    node->setRect(boundingRect());
    return node;
}

QSGTextureProvider *SoftLight::textureProvider() const {
    if (!m_provider) {
        m_provider = new Provider;
        // Its picture comes with the item's next paint.
        QMetaObject::invokeMethod(const_cast<SoftLight *>(this), &QQuickItem::update, Qt::QueuedConnection);
    }
    return m_provider;
}

void SoftLight::releaseResources() {
    if (!m_provider)
        return;
    // Deleted on the render thread, between two frames.
    class Release : public QRunnable {
    public:
        explicit Release(Provider *provider) : m_provider(provider) {}
        void run() override { delete m_provider; }

    private:
        Provider *m_provider;
    };
    if (window())
        window()->scheduleRenderJob(new Release(m_provider), QQuickWindow::BeforeSynchronizingStage);
    else
        delete m_provider;
    m_provider = nullptr;
}

void SoftLight::invalidateSceneGraph() {
    delete m_provider;
    m_provider = nullptr;
}
