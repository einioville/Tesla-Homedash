#version 440

// The car's reflection in a glossy floor and that of Nasu beside it, each from a view of its own
// (items/car/CarView.qml), the nearer over the farther. A source is the scene seen
// from a camera mirrored below the floor; turned upside down it is the reflection as the real
// camera sees it. It fades out over `reach` below the floor's line on screen, as a reflection
// in a polished floor does. Qt Quick's textures are premultiplied, so scaling all four
// channels fades it without darkening its edges.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    // Where the floor under the car's centre is on screen, as a fraction of the height.
    float floorLine;
    // How far below it the reflection has faded out, as a fraction of the height.
    float reach;
    // The reflection's strength where it is clearest, 0–1.
    float strength;
    // 1 where the source's first row is its bottom one, so it is upside down as it comes.
    float fromBottom;
    // How much of Nasu shows, 0–1, and whether she is nearer than the car, 0 or 1.
    float visitorShown;
    float visitorInFront;
    // The part of the mirrored picture her view covers, from its top left, as fractions of the whole.
    float visitorX;
    float visitorY;
    float visitorWidth;
    float visitorHeight;
    // 1 while the charger's cable is open for its glow (resources/car/tether.frag), else 0.
    float pulsing;
};

layout(binding = 1) uniform sampler2D source;
layout(binding = 2) uniform sampler2D visitor;
layout(binding = 3) uniform sampler2D pulse;

void main()
{
    float row = mix(1.0 - qt_TexCoord0.y, qt_TexCoord0.y, fromBottom);
    vec4 car = texture(source, vec2(qt_TexCoord0.x, row));
    // Neither of the others is read where it shows nothing, which is nearly everywhere and always.
    if (pulsing > 0.0)
        car += texture(pulse, vec2(qt_TexCoord0.x, row)) * (pulsing * (1.0 - car.a));
    // The picture is upside down here: its top is at the bottom.
    vec2 part = (vec2(qt_TexCoord0.x, 1.0 - qt_TexCoord0.y) - vec2(visitorX, visitorY))
                / vec2(visitorWidth, visitorHeight);
    vec4 mirrored = car;
    if (visitorShown > 0.0 && min(part.x, part.y) >= 0.0 && max(part.x, part.y) <= 1.0) {
        vec4 her = texture(visitor, vec2(part.x, mix(part.y, 1.0 - part.y, fromBottom))) * visitorShown;
        mirrored = mix(car + her * (1.0 - car.a), her + car * (1.0 - her.a), visitorInFront);
    }
    float fade = 1.0 - smoothstep(floorLine, floorLine + reach, qt_TexCoord0.y);
    fragColor = mirrored * (fade * strength * qt_Opacity);
}
