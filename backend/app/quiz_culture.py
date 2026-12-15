"""Quiz « Nos langues » : questions de culture sur les langues de Guinée, toujours disponibles.

Contrairement au quiz d'écoute (vraies voix validées), ces questions ne sont PAS des données du corpus :
elles sont rédigées par l'équipe et doivent être relues par un linguiste avant diffusion large.
Elles ne rapportent aucun point. Ne mettre ici que des faits établis et vérifiables.
"""
from __future__ import annotations

QUESTIONS: list[dict] = [
    {"q": "Dans quelle région naturelle de Guinée le pular est-il surtout parlé ?",
     "a": "La Moyenne-Guinée (Fouta-Djallon)",
     "d": ["La Basse-Guinée", "La Haute-Guinée", "La Guinée forestière"],
     "e": "Le Fouta-Djallon, en Moyenne-Guinée, est le principal foyer du pular en Guinée."},
    {"q": "Dans quelle région naturelle de Guinée le soussou est-il surtout parlé ?",
     "a": "La Basse-Guinée (Guinée maritime)",
     "d": ["La Moyenne-Guinée", "La Haute-Guinée", "La Guinée forestière"],
     "e": "Le soussou est la langue principale de la Basse-Guinée, sur la côte."},
    {"q": "Dans quelle région naturelle de Guinée le maninka (malinké) est-il surtout parlé ?",
     "a": "La Haute-Guinée",
     "d": ["La Basse-Guinée", "La Moyenne-Guinée", "La Guinée forestière"],
     "e": "Le maninka est la langue principale de la Haute-Guinée (Kankan, Siguiri…)."},
    {"q": "Le kissi, le kpèlè et le toma sont surtout parlés…",
     "a": "En Guinée forestière",
     "d": ["En Basse-Guinée", "En Moyenne-Guinée", "En Haute-Guinée"],
     "e": "Ces trois langues sont parlées dans le sud-est du pays, en Guinée forestière."},
    {"q": "Comment le soussou s'appelle-t-il dans sa propre langue ?",
     "a": "Sosoxui",
     "d": ["Maninkakan", "Pular", "Loma"],
     "e": "Les locuteurs appellent leur langue « sosoxui »."},
    {"q": "Comment le malinké s'appelle-t-il dans sa propre langue ?",
     "a": "Maninkakan",
     "d": ["Sosoxui", "Pular", "Kissi"],
     "e": "« Maninkakan » signifie « la langue des Maninka »."},
    {"q": "Le kpèlè est aussi appelé…",
     "a": "Guerzé",
     "d": ["Loma", "Baga", "Kono"],
     "e": "En Guinée, le kpèlè est souvent appelé « guerzé »."},
    {"q": "Le toma est aussi appelé…",
     "a": "Loma",
     "d": ["Guerzé", "Baga", "Kono"],
     "e": "Ses locuteurs appellent la langue « loma »."},
    {"q": "Qui a créé l'alphabet N'Ko, utilisé pour écrire le maninka ?",
     "a": "Souleymane Kanté",
     "d": ["Camara Laye", "Fodéba Keïta", "Djibril Tamsir Niane"],
     "e": "Souleymane Kanté, né en Guinée, a créé l'alphabet N'Ko en 1949."},
    {"q": "En quelle année l'alphabet N'Ko a-t-il été créé ?",
     "a": "1949",
     "d": ["1925", "1958", "1984"],
     "e": "Souleymane Kanté a créé le N'Ko en 1949 pour écrire les langues mandingues."},
    {"q": "Avant l'alphabet latin, avec quelle écriture le pular a-t-il longtemps été écrit ?",
     "a": "L'ajami (alphabet arabe adapté)",
     "d": ["Le N'Ko", "Le tifinagh", "Le cyrillique"],
     "e": "Au Fouta-Djallon, de nombreux textes en pular ont été écrits en ajami."},
    {"q": "Quelle est la langue officielle de la Guinée ?",
     "a": "Le français",
     "d": ["Le soussou", "Le pular", "L'anglais"],
     "e": "Le français est la langue officielle ; les langues guinéennes sont des langues nationales."},
    {"q": "Combien de régions naturelles compte la Guinée ?",
     "a": "4",
     "d": ["3", "5", "8"],
     "e": "Basse-Guinée, Moyenne-Guinée, Haute-Guinée et Guinée forestière."},
    {"q": "Labé se trouve en…",
     "a": "Moyenne-Guinée",
     "d": ["Basse-Guinée", "Haute-Guinée", "Guinée forestière"],
     "e": "Labé est une grande ville du Fouta-Djallon."},
    {"q": "Kankan se trouve en…",
     "a": "Haute-Guinée",
     "d": ["Basse-Guinée", "Moyenne-Guinée", "Guinée forestière"],
     "e": "Kankan est la principale ville de Haute-Guinée."},
    {"q": "Nzérékoré se trouve en…",
     "a": "Guinée forestière",
     "d": ["Basse-Guinée", "Moyenne-Guinée", "Haute-Guinée"],
     "e": "Nzérékoré est la principale ville de Guinée forestière."},
]


def question_id(i: int) -> str:
    return f"culture-{i}"


def by_id(qid: str) -> dict | None:
    if not qid.startswith("culture-"):
        return None
    try:
        i = int(qid.split("-", 1)[1])
    except ValueError:
        return None
    return QUESTIONS[i] if 0 <= i < len(QUESTIONS) else None
