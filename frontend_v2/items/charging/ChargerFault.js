.pragma library

// The zappi's faults (Charging.fault, its own numbers) in words: what is wrong, why, and what to do.
// Causes and actions are the zappi v2.1 manual's (Fault Codes); 33, 34 and 57 are not in it.
const reset = "Irrota kaapeli autosta ja pidä sitten Zappin valikkopainiketta (kolme viivaa) pohjassa."
const faults = {
    21: ["Väärä kaapeli", "Zappi ei tunnista latauskaapelia.",
         "Irrota kaapeli, tarkista, ettei pistokkeessa ole likaa, ja yritä uudelleen."],
    22: ["Ohjaussignaalin häiriö", "Zappin ja auton välinen ohjaussignaali ei toimi oikein.",
         "Zappi yrittää itse uudelleen. Jos vika jää, irrota kaapeli, tarkista, ettei pistokkeessa ole likaa, ja yritä uudelleen."],
    23: ["Lukitusvika", "Pistokkeen lukitus ei toimi.",
         "Paina pistoke pohjaan asti Zappiin ja pidä sitten valikkopainiketta (kolme viivaa) pohjassa."],
    24: ["Lähtöjännitteen vika", "Zappin lähdössä on väärä jännite.", reset],
    25: ["Maadoitusvika", "Zappin maadoitus on irti tai sen vastus on liian suuri.",
         "Irrota kaapeli autosta ja tarkistuta maadoitus. Pidä sitten Zappin valikkopainiketta (kolme viivaa) pohjassa."],
    26: ["Sisäinen yhteysvika", "Zappi ei saa yhteyttä omiin suojalaitteisiinsa.", reset],
    27: ["Itsetesti epäonnistui", "Zappin suojalaitteet eivät läpäisseet testiä ennen latausta.", reset],
    28: ["Kontaktorivika", "Zappin rele on juuttunut kiinni. Varmistusrele on katkaissut syötön autoon.", reset],
    29: ["Suojaus lauennut", "Zappin vikavirta- tai PEN-suojaus on lauennut.",
         "Irrota kaapeli autosta ja varmista, että vika on poistunut. Pidä sitten Zappin valikkopainiketta (kolme viivaa) pohjassa."],
    30: ["Ylikuormitus", "Auto otti liikaa virtaa, ja Zappi katkaisi latauksen.", reset],
    31: ["Verkkojännitteen vika", "Verkon jännite on liian suuri tai liian pieni, ja Zappi katkaisi latauksen.",
         "Irrota kaapeli autosta. Kun jännite on taas kunnossa, pidä Zappin valikkopainiketta (kolme viivaa) pohjassa."],
    32: ["Jännitteet eivät täsmää", "Zappi ja sen suojalaitteet mittaavat eri lähtöjännitteen.", reset],
    33: ["Väärä vaihejärjestys", "Zappin vaiheet ovat väärässä järjestyksessä.", "Tarkistuta Zappin kytkentä."],
    34: ["Väärä laitteisto", "Zappi on tunnistanut väärän laitteiston.", "Ota yhteys myenergin tukeen."],
    50: ["Lataus estetty", "Auto on yrittänyt aloittaa latauksen toistuvasti, vaikka lataus oli jo valmis.",
         "Irrota kaapeli autosta ja kytke se uudelleen."],
    57: ["Yhteys päälaitteeseen katkennut", "Zappi ei saa yhteyttä myenergi-järjestelmän päälaitteeseen.",
         "Tarkista, että muut myenergi-laitteet ovat päällä."],
    58: ["Verkon mittaus katkennut", "Zappi ei saa lukemaa pääsyötön virta-anturilta.",
         "Tarkistuta, että anturi on paikallaan ja kytketty."],
}

// { title, cause, action } of a fault; one without a number of its own (255) says where to look.
function describe(code) {
    const [title, cause, action] = faults[code] ?? ["Laturissa on vika", "Zappi ilmoittaa viasta mutta ei kerro syytä.",
                                                    "Katso vika Zappin näytöltä."]
    return { title, cause, action }
}
