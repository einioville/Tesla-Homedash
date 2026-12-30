// The mask's windows (mask.frag): smoked, they let some of Nasu through. Blended as nothing of their
// own plus `clear` times what is there, colour and cover alike, so where she is not they leave no mark.
void MAIN()
{
    FRAGCOLOR = vec4(0.0, 0.0, 0.0, clear);
}
