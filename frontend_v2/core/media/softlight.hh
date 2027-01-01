#ifndef FRONTEND_V2_SOFTLIGHT_HH
#define FRONTEND_V2_SOFTLIGHT_HH

#include <QColor>
#include <QImage>
#include <QList>
#include <QPointF>
#include <QQuickItem>
#include <QVariantList>
#include <QVector3D>

/**
 * SoftLight — round pools of soft light drifting over the item (QML `SoftLight`), the light of
 * items/media/MediaBackdrop.qml.
 *
 * Load-bearing:
 *  - **One small picture stretched over the item**, a cell to kCellPx pixels each way, worked out
 *    on the CPU as the light moves: 80 × 50 cells for the window. The light has no detail to lose,
 *    and drawn as four wide blended gradients it took 1.8 of the 5 million pixels every redraw of
 *    the dashboard shades, whatever the redraw is for.
 *  - **Never through a layer or a ShaderEffectSource**, this or what shows part of it elsewhere:
 *    Qt redraws the whole window once more after every change of what a live one copies, 40 times
 *    a second for a light that steps 20. It is a texture provider instead, and the map's rounded
 *    corners (items/tesla/TeslaMap.qml) read the same picture.
 *  - **Opaque where its `base` is**: Qt Quick draws what is opaque front to back, so nothing under it
 *    is shaded, nor it under the map. Blended over the flat colour, a redraw of the dashboard shaded
 *    a window's worth of pixels more, one of its five.
 *  - Half floats, so the picture stretched has no steps but the screen's own.
 */
class SoftLight : public QQuickItem {
    Q_OBJECT
    // One entry per pool, in the item's pixels: { tone: index into `tones`, radius, home: point,
    // reach: point, periods: vector3d (s), phase }. It swings across `reach` about `home`, one
    // swing each periods.x / .y seconds, and breathes a tenth in size each .z.
    Q_PROPERTY(QVariantList glows READ glows WRITE setGlows NOTIFY glowsChanged)
    Q_PROPERTY(QVariantList tones READ tones WRITE setTones NOTIFY tonesChanged)
    // Seconds of drift so far.
    Q_PROPERTY(double clock READ clock WRITE setClock NOTIFY clockChanged)
    // A pool's alpha at its middle.
    Q_PROPERTY(double strength READ strength WRITE setStrength NOTIFY strengthChanged)
    // The one flat colour under the item, laid into the picture, which is then opaque; transparent
    // for the light alone.
    Q_PROPERTY(QColor base READ base WRITE setBase NOTIFY baseChanged)
    // The item's pixels a cell of the picture covers.
    Q_PROPERTY(QSizeF cell READ cell NOTIFY cellChanged)

public:
    explicit SoftLight(QQuickItem *parent = nullptr);
    ~SoftLight() override;

    QVariantList glows() const { return m_glows; }
    void setGlows(const QVariantList &glows);
    QVariantList tones() const { return m_tones; }
    void setTones(const QVariantList &tones);
    double clock() const { return m_clock; }
    void setClock(double clock);
    double strength() const { return m_strength; }
    void setStrength(double strength);
    QColor base() const { return m_base; }
    void setBase(const QColor &base);
    QSizeF cell() const { return m_cell; }

    bool isTextureProvider() const override { return true; }
    QSGTextureProvider *textureProvider() const override;

signals:
    void glowsChanged();
    void tonesChanged();
    void clockChanged();
    void strengthChanged();
    void baseChanged();
    void cellChanged();

protected:
    void geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) override;
    void updatePolish() override;
    QSGNode *updatePaintNode(QSGNode *oldNode, UpdatePaintNodeData *data) override;
    void releaseResources() override;

private slots:
    // Called by Qt Quick on the render thread as the scene graph goes, by this name.
    void invalidateSceneGraph();

private:
    class Provider;
    struct Pool {
        int tone;
        double radius;
        QPointF home;
        QPointF reach;
        QVector3D periods;
        double phase;
    };

    QVariantList m_glows;
    QVariantList m_tones;
    QList<Pool> m_pools;
    QList<QColor> m_colors;
    double m_clock = 0;
    double m_strength = 1;
    QColor m_base = Qt::transparent;
    QSizeF m_cell{1, 1};

    QImage m_picture;
    bool m_fresh = false;
    // On the render thread, as the texture it hands out.
    mutable Provider *m_provider = nullptr;
};

#endif  // FRONTEND_V2_SOFTLIGHT_HH
