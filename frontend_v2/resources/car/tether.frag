// The home charger's cable as the model has it (items/car/CarView.qml). `open`, it writes its light
// with no cover (alpha 0, premultiplied), so what lies under the car's view shows through it with the
// cable's light added: the same cable, black but for its glow (pulse.frag), in a view of its own.
void MAIN()
{
    BASE_COLOR = vec4(cableColor.rgb, 1.0);
    ROUGHNESS = cableRoughness;
}

void POST_PROCESS()
{
    COLOR_SUM.a = 1.0 - open;
}
