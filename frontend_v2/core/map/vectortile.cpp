#include "vectortile.hh"

#include <cstring>

namespace vectortile {
namespace {

// Protobuf's wire types, as MVT uses them.
enum Wire { Varint = 0, Fixed64 = 1, Bytes = 2, Fixed32 = 5 };

// Reads protobuf fields off a byte range. A truncated or malformed field clears `ok` and ends
// the range, so a caller's loop stops instead of reading past it.
class Reader {
public:
    Reader(const char *begin, const char *end) : m_at(begin), m_end(end) {}
    explicit Reader(const QByteArray &bytes) : Reader(bytes.constData(), bytes.constData() + bytes.size()) {}

    bool ok = true;

    // The next field's number and wire type; false at the end.
    bool next(quint32 *field, int *wire) {
        if (m_at >= m_end || !ok)
            return false;
        const quint64 key = varint();
        *field = quint32(key >> 3);
        *wire = int(key & 7);
        return ok;
    }

    quint64 varint() {
        quint64 value = 0;
        for (int shift = 0; shift < 64; shift += 7) {
            if (m_at >= m_end)
                return fail();
            const quint8 byte = quint8(*m_at++);
            value |= quint64(byte & 0x7F) << shift;
            if (!(byte & 0x80))
                return value;
        }
        return fail();
    }

    // A length-delimited field's bytes, as a range of its own.
    Reader bytes() {
        const quint64 length = varint();
        if (!ok || length > quint64(m_end - m_at)) {
            fail();
            return Reader(m_end, m_end);
        }
        const char *begin = m_at;
        m_at += length;
        return Reader(begin, m_at);
    }

    QString string() {
        Reader r = bytes();
        return QString::fromUtf8(r.m_at, r.m_end - r.m_at);
    }

    bool equals(const QByteArray &text) const {
        return m_end - m_at == text.size() && std::memcmp(m_at, text.constData(), text.size()) == 0;
    }

    template <typename T>
    T fixed() {
        T value{};
        if (m_end - m_at < qptrdiff(sizeof(T))) {
            fail();
            return value;
        }
        std::memcpy(&value, m_at, sizeof(T));   // little-endian on the wire, as on every target
        m_at += sizeof(T);
        return value;
    }

    void skip(int wire) {
        switch (wire) {
        case Varint: varint(); break;
        case Fixed64: fixed<quint64>(); break;
        case Bytes: bytes(); break;
        case Fixed32: fixed<quint32>(); break;
        default: fail();
        }
    }

    bool atEnd() const { return m_at >= m_end; }

private:
    quint64 fail() {
        ok = false;
        m_at = m_end;
        return 0;
    }

    const char *m_at;
    const char *m_end;
};

qint64 zigzag(quint64 value) {
    return qint64(value >> 1) ^ -qint64(value & 1);
}

QVariant readValue(Reader r) {
    quint32 field;
    int wire;
    QVariant value;
    while (r.next(&field, &wire)) {
        switch (field) {
        case 1: value = r.string(); break;
        case 2: value = double(r.fixed<float>()); break;
        case 3: value = r.fixed<double>(); break;
        case 4: value = qint64(r.varint()); break;
        case 5: value = r.varint(); break;
        case 6: value = zigzag(r.varint()); break;
        case 7: value = r.varint() != 0; break;
        default: r.skip(wire);
        }
    }
    return value;
}

QList<quint32> packed(Reader r) {
    QList<quint32> out;
    while (!r.atEnd() && r.ok)
        out.append(quint32(r.varint()));
    return out;
}

// Geometry commands: MoveTo (1) and LineTo (2) take `count` zigzag x, y pairs relative to the
// cursor; ClosePath (7) takes none.
QList<QPolygonF> readGeometry(const QList<quint32> &commands, Feature::Type type) {
    QList<QPolygonF> parts;
    qint64 x = 0;
    qint64 y = 0;
    int i = 0;
    while (i < commands.size()) {
        const quint32 command = commands[i++];
        const int id = int(command & 7);
        const int count = int(command >> 3);
        if (id == 7) {
            if (!parts.isEmpty() && !parts.last().isEmpty())
                parts.last().append(parts.last().first());
            continue;
        }
        if ((id != 1 && id != 2) || i + 2 * count > commands.size())
            break;
        for (int n = 0; n < count; ++n) {
            x += zigzag(commands[i++]);
            y += zigzag(commands[i++]);
            if (id == 1 || parts.isEmpty())
                parts.append(QPolygonF());
            parts.last().append(QPointF(double(x), double(y)));
        }
    }
    if (type == Feature::Line)
        parts.removeIf([](const QPolygonF &part) { return part.size() < 2; });
    return parts;
}

}  // namespace

Layer readLayer(const QByteArray &tile, const QByteArray &name, bool *ok) {
    Layer layer;
    Reader tileReader(tile);
    quint32 field;
    int wire;
    while (tileReader.next(&field, &wire)) {
        if (field != 3 || wire != Bytes) {
            tileReader.skip(wire);
            continue;
        }
        Reader layerReader = tileReader.bytes();

        // A layer's keys and values may follow the features that index them, so the features
        // are kept as ranges and read once the layer is through.
        bool named = false;
        QList<QString> keys;
        QList<QVariant> values;
        QList<Reader> features;
        while (layerReader.next(&field, &wire)) {
            if (field == 1 && wire == Bytes) {
                named = layerReader.bytes().equals(name);
                if (!named)
                    break;
            } else if (field == 2 && wire == Bytes) {
                features.append(layerReader.bytes());
            } else if (field == 3 && wire == Bytes) {
                keys.append(layerReader.string());
            } else if (field == 4 && wire == Bytes) {
                values.append(readValue(layerReader.bytes()));
            } else if (field == 5 && wire == Varint) {
                layer.extent = double(layerReader.varint());
            } else {
                layerReader.skip(wire);
            }
        }
        if (!named)
            continue;
        if (!layerReader.ok) {
            if (ok)
                *ok = false;
            return {};
        }

        for (Reader featureReader : features) {
            Feature feature;
            QList<quint32> tags;
            QList<quint32> geometry;
            while (featureReader.next(&field, &wire)) {
                if (field == 2 && wire == Bytes)
                    tags = packed(featureReader.bytes());
                else if (field == 3 && wire == Varint)
                    feature.type = Feature::Type(featureReader.varint());
                else if (field == 4 && wire == Bytes)
                    geometry = packed(featureReader.bytes());
                else
                    featureReader.skip(wire);
            }
            if (!featureReader.ok || feature.type == Feature::Point || feature.type == Feature::Unknown)
                continue;
            for (int i = 0; i + 1 < tags.size(); i += 2) {
                if (tags[i] < quint32(keys.size()) && tags[i + 1] < quint32(values.size()))
                    feature.tags.insert(keys[tags[i]], values[tags[i + 1]]);
            }
            feature.parts = readGeometry(geometry, feature.type);
            if (!feature.parts.isEmpty())
                layer.features.append(std::move(feature));
        }
        if (ok)
            *ok = true;
        return layer;
    }
    if (ok)
        *ok = tileReader.ok;
    return layer;
}

}  // namespace vectortile
