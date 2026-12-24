#version 440

// The car's reflection in a glossy floor (items/car/CarView.qml). The source is the scene seen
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
};

layout(binding = 1) uniform sampler2D source;

void main()
{
    float row = mix(1.0 - qt_TexCoord0.y, qt_TexCoord0.y, fromBottom);
    vec4 mirrored = texture(source, vec2(qt_TexCoord0.x, row));
    float fade = 1.0 - smoothstep(floorLine, floorLine + reach, qt_TexCoord0.y);
    fragColor = mirrored * (fade * strength * qt_Opacity);
}
