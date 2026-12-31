// The car's glass (items/car/CarView.qml): one material in the model covers the windows and the
// headlight covers alike, and the two want different glass — the windows smoked dark as in the
// Tesla app, the headlight covers clear and bright. The covers are the glass in the front of the
// car (from `lampFrom` along it, 1 the nose; the windscreen starts near 0.45), so the look is
// chosen by place.
//
// Otherwise it is Qt's PrincipledMaterial glass worked out as its shader does it (Qt 6.12):
// dielectric, IOR 1.5, the probe's light compressed by 1 - exp(-light * exposure), Karis's
// analytic environment BRDF. specularTint dims the reflection toward the glass's own colour, the
// only way to dim its white term, which specularAmount leaves alone.
VARYING vec3 modelPosition;

SHARED_VARS {
    float lamp;
};

vec2 environmentBrdf(float nv, float roughness)
{
    const vec4 c0 = vec4(-1.0, -0.0275, -0.572, 0.022);
    const vec4 c1 = vec4(1.0, 0.0425, 1.04, -0.04);
    vec4 r = roughness * c0 + c1;
    float a004 = min(r.x * r.x, exp2(-9.28 * nv)) * r.x + r.y;
    return vec2(-1.04, 1.04) * a004 + r.zw;
}

void MAIN()
{
    SHARED.lamp = smoothstep(lampFrom, lampFrom + 0.05, dot(modelPosition - carCentre, noseAxis));
    BASE_COLOR = vec4(mix(windowColor.rgb, lampColor.rgb, SHARED.lamp), mix(windowOpacity, lampOpacity, SHARED.lamp));
    METALNESS = 0.0;
    ROUGHNESS = glassRoughness;
    SPECULAR_AMOUNT = mix(windowReflection, lampReflection, SHARED.lamp);
}

void IBL_PROBE()
{
    vec3 n = normalize(NORMAL);
    vec3 v = normalize(VIEW_VECTOR);
    float nv = clamp(dot(n, v), 0.0, 1.0);

    float f0 = 0.04;
    float fresnel = SPECULAR_AMOUNT * (f0 + (max(1.0 - ROUGHNESS, f0) - f0) * pow(1.0 - nv, 5.0));
    vec2 brdf = environmentBrdf(nv, ROUGHNESS);
    vec3 tint = mix(vec3(1.0), BASE_COLOR.rgb, mix(windowTint, lampTint, SHARED.lamp));

    vec3 reflected = vec3(1.0) - exp(-textureLod(IBL_TEXTURE, IBL_ORIENTATION * reflect(-v, n),
                                                 clamp(ROUGHNESS * 5.0, 0.0, IBL_MAXMIPMAP)).rgb * IBL_EXPOSE);
    vec3 irradiance = vec3(1.0) - exp(-textureLod(IBL_TEXTURE, IBL_ORIENTATION * n, IBL_MAXMIPMAP).rgb * IBL_EXPOSE);

    SPECULAR += AO_FACTOR * tint * reflected * (fresnel * brdf.x + brdf.y);
    DIFFUSE += AO_FACTOR * BASE_COLOR.rgb * (1.0 - fresnel) * irradiance;

    // The charger's lamp by night: a spot aimed at the middle of the roof, a warm glow on the glass facing it, a
    // little of it from the seats behind, and its own glint. Fitted to what a SpotLight of Qt's gave.
    if (lampGlow > 0.0) {
        vec3 lamp = vec3(lampX, lampY, lampZ);
        vec3 toLamp = lamp - VAR_WORLD_POSITION;
        float far = dot(toLamp, toLamp);
        toLamp *= inversesqrt(far);
        float spot = smoothstep(0.342, 0.906, dot(toLamp, normalize(lamp - vec3(0.0, lampAimY, 0.0))));
        float glint = pow(max(0.0, dot(n, normalize(toLamp + v))), 1200.0);
        DIFFUSE += lampLight.rgb * (lampGlow * spot / (1.0 + far) * (max(0.0, dot(n, toLamp)) + 0.08 + 40.0 * glint));
    }
}
