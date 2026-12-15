"""Scènes illustrées pour le module Images (dessins simples, charte EchoGuinée, licence CC BY 4.0).

Chaque scène sert à faire décrire une situation du quotidien, à l'oral ou par écrit. Les dessins sont
volontairement sobres : ce qui compte est la description dans la langue, pas l'illustration.
Format : (clé de stockage, concept, texte alternatif, consigne, domaine, SVG).
"""
from __future__ import annotations

_BG = '<rect width="640" height="400" fill="#F2F5F8"/>'
_GROUND = '<rect x="0" y="320" width="640" height="80" fill="#E3E8EE"/>'


def _svg(label: str, body: str) -> str:
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 400" role="img" aria-label="{label}">'
            f"{_BG}{body}</svg>")


def _person(x: int, y: int = 230, color: str = "#0B1F3B", scale: float = 1.0) -> str:
    r, w, h = 22 * scale, 44 * scale, 80 * scale
    return (f'<circle cx="{x}" cy="{y - h / 2 - r}" r="{r}" fill="{color}"/>'
            f'<rect x="{x - w / 2}" y="{y - h / 2}" width="{w}" height="{h}" rx="{14 * scale}" fill="{color}"/>')


SCENES: list[tuple[str, str, str, str, str, str]] = [
    ("images/ecole.svg", "école", "Une maîtresse au tableau devant des élèves assis",
     "Décris ce qui se passe dans cette classe.", "education",
     _svg("Salle de classe", _GROUND
          + '<rect x="70" y="70" width="300" height="160" rx="6" fill="#1F4E3D"/>'
          + '<text x="100" y="130" font-size="30" fill="#FFFFFF">1 + 2 = 3</text>'
          + '<text x="100" y="180" font-size="26" fill="#FFFFFF">a b c d</text>'
          + _person(430, 260, "#F57C00")
          + '<rect x="110" y="300" width="120" height="16" fill="#8A5A2B"/><rect x="300" y="300" width="120" height="16" fill="#8A5A2B"/>'
          + _person(150, 300, "#0B1F3B", .7) + _person(200, 300, "#0B1F3B", .7)
          + _person(340, 300, "#0B1F3B", .7) + _person(390, 300, "#0B1F3B", .7))),

    ("images/sante.svg", "centre de santé", "Un centre de santé avec une croix verte et une personne qui attend",
     "Décris ce que tu vois devant le centre de santé.", "sante",
     _svg("Centre de santé", _GROUND
          + '<rect x="120" y="120" width="300" height="200" fill="#FFFFFF" stroke="#C9D3DE" stroke-width="4"/>'
          + '<path d="M100 125 L270 60 L440 125 Z" fill="#0B1F3B"/>'
          + '<rect x="250" y="150" width="40" height="110" fill="#2E9E5B"/><rect x="215" y="185" width="110" height="40" fill="#2E9E5B"/>'
          + '<rect x="245" y="270" width="50" height="50" fill="#C9D3DE"/>'
          + _person(520, 300, "#F57C00") + '<rect x="470" y="300" width="100" height="14" fill="#8A5A2B"/>')),

    ("images/gare.svg", "gare routière", "Un minibus chargé de bagages à la gare routière",
     "Décris ce qui se passe à la gare routière.", "transport",
     _svg("Gare routière", _GROUND
          + '<rect x="90" y="170" width="380" height="130" rx="20" fill="#F57C00"/>'
          + '<rect x="120" y="190" width="70" height="50" rx="6" fill="#FFFFFF"/><rect x="205" y="190" width="70" height="50" rx="6" fill="#FFFFFF"/>'
          + '<rect x="290" y="190" width="70" height="50" rx="6" fill="#FFFFFF"/><rect x="375" y="190" width="70" height="50" rx="6" fill="#FFFFFF"/>'
          + '<circle cx="160" cy="305" r="28" fill="#0B1F3B"/><circle cx="400" cy="305" r="28" fill="#0B1F3B"/>'
          + '<rect x="140" y="130" width="80" height="40" rx="6" fill="#8A5A2B"/><rect x="230" y="140" width="70" height="30" rx="6" fill="#7BA84A"/>'
          + '<rect x="310" y="125" width="90" height="45" rx="6" fill="#C9D3DE"/>'
          + _person(540, 300, "#0B1F3B"))),

    ("images/cuisine.svg", "cuisine", "Une femme remue une marmite posée sur trois pierres au feu de bois",
     "Décris ce que cette personne prépare.", "quotidien",
     _svg("Cuisine au feu de bois", _GROUND
          + '<ellipse cx="300" cy="300" rx="90" ry="18" fill="#8A8F99"/>'
          + '<path d="M260 300 Q280 250 300 300 Q320 240 340 300" fill="#F57C00"/>'
          + '<path d="M215 230 H385 L370 290 H230 Z" fill="#0B1F3B"/>'
          + '<path d="M280 215 Q290 190 280 170 M310 215 Q320 190 310 170" stroke="#C9D3DE" stroke-width="6" fill="none"/>'
          + _person(470, 300, "#F57C00")
          + '<path d="M450 250 L330 200" stroke="#8A5A2B" stroke-width="8" stroke-linecap="round"/>')),

    ("images/champ.svg", "champ", "Un agriculteur travaille son champ avec une houe sous le soleil",
     "Décris le travail de cette personne dans le champ.", "agriculture",
     _svg("Travail au champ",
          '<circle cx="540" cy="80" r="40" fill="#F57C00"/>'
          + '<rect x="0" y="250" width="640" height="150" fill="#7BA84A"/>'
          + ''.join(f'<path d="M{x} 300 Q{x + 6} 270 {x + 12} 300" stroke="#2E6B2E" stroke-width="4" fill="none"/>'
                    for x in range(30, 620, 40))
          + _person(300, 260, "#0B1F3B")
          + '<path d="M320 230 L400 300" stroke="#8A5A2B" stroke-width="8" stroke-linecap="round"/>'
          + '<path d="M390 290 L420 310 L400 318 Z" fill="#8A8F99"/>')),

    ("images/peche.svg", "pêche", "Deux pêcheurs dans une pirogue lancent un filet sur l'eau",
     "Décris ce que font ces pêcheurs.", "quotidien",
     _svg("Pêche en pirogue",
          '<rect x="0" y="230" width="640" height="170" fill="#4A90C2"/>'
          + '<path d="M150 250 L490 250 L450 300 L190 300 Z" fill="#8A5A2B"/>'
          + _person(260, 250, "#0B1F3B", .9) + _person(380, 250, "#F57C00", .9)
          + '<path d="M400 200 Q480 160 560 260" stroke="#0B1F3B" stroke-width="3" fill="none" stroke-dasharray="6 6"/>'
          + '<path d="M60 330 Q90 320 120 330 M500 350 Q530 340 560 350" stroke="#FFFFFF" stroke-width="4" fill="none"/>')),

    ("images/pluie.svg", "pluie", "Il pleut ; une personne s'abrite sous un parapluie",
     "Décris le temps qu'il fait et ce que fait cette personne.", "quotidien",
     _svg("Jour de pluie", _GROUND
          + '<ellipse cx="200" cy="90" rx="110" ry="45" fill="#8A8F99"/><ellipse cx="380" cy="80" rx="130" ry="50" fill="#8A8F99"/>'
          + ''.join(f'<path d="M{x} {140 + (x % 3) * 20} L{x - 10} {170 + (x % 3) * 20}" stroke="#4A90C2" stroke-width="4" stroke-linecap="round"/>'
                    for x in range(90, 560, 35))
          + _person(320, 300, "#0B1F3B")
          + '<path d="M240 200 Q320 130 400 200 Z" fill="#F57C00"/><path d="M320 200 V245" stroke="#0B1F3B" stroke-width="5"/>')),

    ("images/football.svg", "football", "Des jeunes jouent au football ; le ballon va vers le but",
     "Raconte ce qui se passe dans ce match.", "loisirs",
     _svg("Match de football",
          '<rect x="0" y="200" width="640" height="200" fill="#7BA84A"/>'
          + '<rect x="520" y="200" width="90" height="100" fill="none" stroke="#FFFFFF" stroke-width="6"/>'
          + '<circle cx="420" cy="300" r="16" fill="#FFFFFF" stroke="#0B1F3B" stroke-width="3"/>'
          + _person(200, 300, "#F57C00") + _person(330, 300, "#0B1F3B") + _person(560, 300, "#F57C00", .9))),

    ("images/repas.svg", "repas en famille", "Une famille partage un grand plat autour d'une natte",
     "Décris ce repas : qui est là, que mange-t-on ?", "quotidien",
     _svg("Repas en famille", _GROUND
          + '<ellipse cx="320" cy="320" rx="220" ry="40" fill="#E7C07A"/>'
          + '<ellipse cx="320" cy="300" rx="90" ry="26" fill="#FFFFFF" stroke="#C9D3DE" stroke-width="4"/>'
          + '<ellipse cx="320" cy="292" rx="70" ry="16" fill="#F2A33A"/>'
          + _person(150, 290, "#0B1F3B", .9) + _person(250, 250, "#F57C00", .8)
          + _person(400, 250, "#0B1F3B", .8) + _person(500, 290, "#F57C00", .9))),

    ("images/puits.svg", "point d'eau", "Des personnes remplissent des bidons à une pompe à eau",
     "Décris ce qui se passe au point d'eau.", "quotidien",
     _svg("Pompe à eau", _GROUND
          + '<rect x="280" y="150" width="40" height="170" fill="#4A6FA5"/>'
          + '<path d="M300 160 L380 130" stroke="#4A6FA5" stroke-width="12" stroke-linecap="round"/>'
          + '<path d="M280 210 H240 V230" stroke="#4A6FA5" stroke-width="12" fill="none"/>'
          + '<rect x="215" y="270" width="50" height="50" rx="6" fill="#F2A33A"/>'
          + '<rect x="380" y="280" width="40" height="40" rx="6" fill="#2E9E5B"/><rect x="430" y="280" width="40" height="40" rx="6" fill="#D64B2A"/>'
          + _person(150, 300, "#0B1F3B") + _person(520, 300, "#F57C00"))),

    ("images/kiosque.svg", "kiosque de crédit", "Un kiosque qui vend du crédit téléphonique ; un client tend son téléphone",
     "Décris ce que le client demande au vendeur.", "telecom",
     _svg("Kiosque de crédit téléphonique", _GROUND
          + '<rect x="120" y="150" width="240" height="170" fill="#F57C00"/>'
          + '<rect x="140" y="100" width="200" height="50" fill="#0B1F3B"/>'
          + '<text x="240" y="134" font-size="26" fill="#FFFFFF" text-anchor="middle">CRÉDIT</text>'
          + '<rect x="160" y="190" width="160" height="60" fill="#FFFFFF"/>'
          + _person(240, 250, "#0B1F3B", .8)
          + _person(470, 300, "#0B1F3B")
          + '<rect x="400" y="190" width="30" height="50" rx="6" fill="#0B1F3B" stroke="#FFFFFF" stroke-width="3"/>')),

    ("images/moto.svg", "moto-taxi", "Un conducteur de moto-taxi transporte un passager",
     "Décris ce trajet : où vont-ils, à ton avis ?", "transport",
     _svg("Moto-taxi", _GROUND
          + '<circle cx="190" cy="300" r="40" fill="none" stroke="#0B1F3B" stroke-width="12"/>'
          + '<circle cx="450" cy="300" r="40" fill="none" stroke="#0B1F3B" stroke-width="12"/>'
          + '<path d="M190 300 L280 240 H400 L450 300" stroke="#D64B2A" stroke-width="16" fill="none" stroke-linejoin="round"/>'
          + '<path d="M400 240 L420 200 H450" stroke="#0B1F3B" stroke-width="8" fill="none"/>'
          + _person(350, 230, "#F57C00", .9) + _person(285, 230, "#0B1F3B", .9))),

    ("images/couture.svg", "atelier de couture", "Un tailleur coud un tissu coloré à la machine",
     "Décris ce que fabrique ce tailleur.", "metiers",
     _svg("Atelier de couture", _GROUND
          + '<rect x="150" y="240" width="320" height="20" fill="#8A5A2B"/><rect x="170" y="260" width="16" height="60" fill="#8A5A2B"/>'
          + '<rect x="434" y="260" width="16" height="60" fill="#8A5A2B"/>'
          + '<path d="M260 240 V170 H380 V200 H300 V240 Z" fill="#0B1F3B"/>'
          + '<rect x="200" y="222" width="220" height="18" fill="#F57C00"/>'
          + ''.join(f'<circle cx="{x}" cy="231" r="4" fill="#FFFFFF"/>' for x in range(212, 420, 22))
          + _person(520, 300, "#0B1F3B"))),

    ("images/fete.svg", "fête", "Des musiciens jouent du djembé et des personnes dansent",
     "Raconte cette fête : la musique, la danse, les invités.", "culture",
     _svg("Fête avec djembé", _GROUND
          + '<path d="M140 250 H200 L190 320 H150 Z" fill="#8A5A2B"/><ellipse cx="170" cy="250" rx="30" ry="10" fill="#E7C07A"/>'
          + _person(110, 300, "#0B1F3B", .9)
          + _person(330, 290, "#F57C00") + _person(450, 290, "#2E9E5B")
          + '<path d="M300 200 L270 170 M360 200 L390 170 M420 200 L400 165 M480 200 L510 170" stroke="#0B1F3B" stroke-width="8" stroke-linecap="round"/>'
          + '<text x="560" y="120" font-size="40" fill="#F57C00">♪</text><text x="230" y="110" font-size="34" fill="#0B1F3B">♫</text>')),
]
