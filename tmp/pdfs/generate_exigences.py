from pathlib import Path
from html import escape
import re

from reportlab.lib import colors
from reportlab.lib.enums import TA_LEFT
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.platypus import SimpleDocTemplate, Paragraph, Spacer, Table, TableStyle, PageBreak, KeepTogether
from reportlab.pdfgen import canvas

ROOT = Path('/Users/Amine/Desktop/program/ie/G_MIX_finale')
OUT = ROOT / 'output/pdf/G_MIX_Exigences_jeu_pedagogique_pour_Claude.pdf'
FONT = ROOT / 'godot/assets/fonts'
pdfmetrics.registerFont(TTFont('Inter', str(FONT / 'Inter-Regular.ttf')))
pdfmetrics.registerFont(TTFont('InterBold', str(FONT / 'Inter-SemiBold.ttf')))
pdfmetrics.registerFontFamily('Inter', normal='Inter', bold='InterBold', italic='Inter', boldItalic='InterBold')
pdfmetrics.registerFont(TTFont('DMMono', str(FONT / 'DMMono.ttf')))
NAVY = colors.HexColor('#173449')
TEAL = colors.HexColor('#087E8B')
INK = colors.HexColor('#213445')
MUTED = colors.HexColor('#526675')
PALE = colors.HexColor('#EDF5F6')
LINE = colors.HexColor('#D7E2E8')
AMBER = colors.HexColor('#FFF4DF')
W, H = A4
WIDTH = W - 88
styles = {
    'title': ParagraphStyle('title', fontName='InterBold', fontSize=30, leading=35, textColor=NAVY, spaceAfter=18),
    'h1': ParagraphStyle('h1', fontName='InterBold', fontSize=19, leading=23, textColor=NAVY, spaceAfter=14),
    'h2': ParagraphStyle('h2', fontName='InterBold', fontSize=11.3, leading=15, textColor=TEAL, spaceBefore=12, spaceAfter=6),
    'body': ParagraphStyle('body', fontName='Inter', fontSize=9.3, leading=13.1, textColor=INK, spaceAfter=7),
    'small': ParagraphStyle('small', fontName='Inter', fontSize=8, leading=11, textColor=MUTED, spaceAfter=5),
    'cell': ParagraphStyle('cell', fontName='Inter', fontSize=8.25, leading=11.2, textColor=INK),
    'th': ParagraphStyle('th', fontName='InterBold', fontSize=8.25, leading=11.2, textColor=colors.white),
    'code': ParagraphStyle('code', fontName='DMMono', fontSize=7.45, leading=10.6, textColor=NAVY, spaceAfter=6),
    'tag': ParagraphStyle('tag', fontName='InterBold', fontSize=9, leading=12, textColor=TEAL, spaceAfter=10),
}
story = []
sections = []


def p(text, style='body'):
    story.append(Paragraph(text, styles[style]))


def h(text):
    p(text, 'h2')


def bullet(text):
    p('- ' + text)


def callout(label, text, warning=False):
    t = Table([[Paragraph(f'<b>{label}</b><br/>{text}', styles['body'])]], colWidths=[WIDTH])
    t.setStyle(TableStyle([
        ('BACKGROUND', (0, 0), (-1, -1), AMBER if warning else PALE),
        ('BOX', (0, 0), (-1, -1), .5, LINE),
        ('LEFTPADDING', (0, 0), (-1, -1), 11), ('RIGHTPADDING', (0, 0), (-1, -1), 11),
        ('TOPPADDING', (0, 0), (-1, -1), 9), ('BOTTOMPADDING', (0, 0), (-1, -1), 3),
    ]))
    story.extend([t, Spacer(1, 8)])


def table(headers, rows, widths):
    data = [[Paragraph(str(x), styles['th']) for x in headers]]
    data += [[Paragraph(str(x), styles['cell']) for x in row] for row in rows]
    t = Table(data, colWidths=[WIDTH * v for v in widths], repeatRows=1, hAlign='LEFT')
    t.setStyle(TableStyle([
        ('BACKGROUND', (0, 0), (-1, 0), NAVY), ('VALIGN', (0, 0), (-1, -1), 'TOP'),
        ('ROWBACKGROUNDS', (0, 1), (-1, -1), [colors.white, colors.HexColor('#F4F7F9')]),
        ('LINEBELOW', (0, 0), (-1, 0), .6, NAVY),
        ('LINEBELOW', (0, 1), (-1, -1), .35, LINE),
        ('LEFTPADDING', (0, 0), (-1, -1), 7), ('RIGHTPADDING', (0, 0), (-1, -1), 7),
        ('TOPPADDING', (0, 0), (-1, -1), 4 if headers[0] == 'Test' else 6),
        ('BOTTOMPADDING', (0, 0), (-1, -1), 4 if headers[0] == 'Test' else 6),
    ]))
    story.extend([t, Spacer(1, 8)])


def code(text):
    lines = text.strip('\n').splitlines()
    for line in lines:
        p(escape(line).replace(' ', '&#160;') or '&#160;', 'code')


def page(n, title, subtitle):
    if story:
        story.append(PageBreak())
    sections.append((n, title))
    p(f'CAHIER D\'EXIGENCES / {n:02d}', 'tag')
    p(title, 'h1')
    p(subtitle, 'small')


def refs(text):
    h('Points d\'entrée dans le dépôt')
    p(escape(text), 'small')


# 01 ---------------------------------------------------------------------------
page(1, 'Rendre G-MIX jouable\net pédagogique'.replace('\n', '<br/>'),
     'Mandat de réalisation pour Claude - version 1.0 - 8 décembre 2026')
p('Le générateur construit déjà le monde, les paramètres et les assets. Ce document prescrit les ajouts qui transforment ce monde en une activité de formation : objectifs observables, missions, décisions, crises, tablette utile, supervision et débrief.')
callout('Résultat attendu', 'Un formateur crée une séance, choisit ses objectifs et son scénario, suit ses équipes et examine leurs raisonnements. Un joueur comprend sa mission, consulte les données, décide dans son rôle et retrouve les conséquences de ses décisions.')
h('Mandat à Claude')
bullet('Implémenter les exigences identifiées par un code dans ce document. Réutiliser le moteur Python, les routes FastAPI, les lobbies et les composants Godot existants.')
bullet('Commencer par vérifier le dépôt réel. Les chemins cités sont des points d\'entrée, pas une certification de fonctionnement visuel. Présenter les écarts significatifs et poursuivre les lots indépendants.')
bullet('Conserver les modifications locales : le dépôt était déjà modifié au moment de la lecture. Établir un état initial et ne pas attribuer ces changements à cette mission.')
h('Choix de départ à appliquer')
table(['Décision', 'Règle de réalisation'], [
    ['Temps', 'Conserver la simulation hebdomadaire. Aucun nouveau moteur temps réel dans ce chantier.'],
    ['Modes', 'Une simulation hebdomadaire et un mode guidé MODULIA explicites ; résultats et rythmes distincts.'],
    ['Évaluation', 'Performance industrielle, activité et compréhension présentées séparément. Appréciation humaine du raisonnement.'],
    ['Calculs', 'Coûts, KPI, effets de crise et transitions officiels calculés côté serveur.'],
    ['Première livraison', 'Une mission hebdomadaire complète avec crise, décision, preuve et débrief, puis extension.'],
], [.22, .78])
h('Lecture du document')
p('État et réemploi : p. 2. Objectifs : p. 3. KPI : p. 4. Dashboard : p. 5. Scénarios : p. 6-7. Crises et signes : p. 8-9. Tablette : p. 10. Évaluation : p. 11. Contrats et API : p. 12-13. MODULIA : p. 14. Lots : p. 15. Recette : p. 16. Commandes et mandat : p. 17.', 'small')

# 02 ---------------------------------------------------------------------------
page(2, 'État constaté et composants à réutiliser',
     'Lecture locale : HEAD 8da61a5, branche contribution_amine_2_base_sur_romain, avec changements non commités. Réexaminer ce point au démarrage.')
table(['Composant actuel', 'Localisation', 'Usage demandé'], [
    ['Contrat du jeu', 'backend/gmix/game/spec.py', 'Étendre SimSpec, DesignObjective et TutorialStep avec des champs facultatifs compatibles.'],
    ['Conception IA', 'backend/gmix/llm/design_team.py<br/>backend/gmix/game/design_pipeline.py', 'Réutiliser design.objectives, notions, indicateurs et questions existants.'],
    ['Génération / référence', 'backend/gmix/game/generation.py<br/>backend/gmix/game/factory_generation.py', 'Conserver generate, autopilot_check et le calibrage des cibles.'],
    ['Décisions / tours', 'backend/gmix/game/engine.py<br/>backend/gmix/game/factory_game.py', 'Réutiliser act, advance, public_state, critères, faits et journal.'],
    ['Simulation physique', 'backend/gmix/game/factory.py', 'Conserver le flux opérationnel et le hasard à graine.'],
    ['Équipes / état partagé', 'backend/gmix/api/routes/lobbies.py<br/>backend/gmix/api/routes/groups.py', 'Verrou de ligne, rôles, état PostgreSQL et diffusion existante.'],
    ['Tablette / outils', 'godot/scenes/tablet/<br/>godot/scenes/world/hud.gd', 'Réutiliser panneaux, formulaires, SurExel et carte schématique.'],
    ['Crises / personnages', 'ai/packs/usine.yaml<br/>godot/scenes/world/npc.gd', 'Étendre alertes et faits ; conserver le point d\'exclamation urgent des PNJ.'],
    ['Débrief / supervision', 'godot/scenes/debrief/debrief.gd<br/>godot/scenes/group/group_screen.gd', 'Compléter les vues existantes et leurs courbes.'],
    ['MODULIA', 'ai/scenarios/modulia.yaml<br/>backend/gmix/game/scenario.py<br/>godot/scenes/tablet/scenario_view.gd', 'Conserver les calculs et le barème ; achever l\'intégration du parcours.'],
], [.21, .41, .38])
callout('Écarts vérifiés à traiter', 'Le moteur sauvegarde une chronologie, mais world.gd affiche l\'état de fin de tour. SurExel reste local et son import remplace la grille. Les objectifs IA ne constituent pas encore un suivi d\'apprentissage. Le bilan MODULIA ne clôt pas à lui seul la simulation hebdomadaire.', True)
p('L\'application integrations/amine/source est une simulation web indépendante. Ne pas la prendre pour le backend de la partie Godot. docs/business_game/README.md classe l\'ancien AGENTS.md comme organisation abandonnée ; les ajouts locaux MODULIA doivent néanmoins être lus.', 'small')

# 03 ---------------------------------------------------------------------------
page(3, 'Objectifs pédagogiques observables',
     'Exigences PED-01 à PED-05. Le formateur choisit de 2 à 4 objectifs par jeu ; le générateur actuel accepte déjà cette cardinalité.')
table(['ID / compétence', 'Situation et décision', 'Preuve à recueillir'], [
    ['O-APP<br/>Anticiper', 'Comparer stock, consommation et délai ; choisir l\'offre et le nombre de palettes.', 'Besoin estimé, offre retenue, justification et commande réellement exécutée.'],
    ['O-FLUX<br/>Piloter', 'Ajuster les prochains OF à la demande et aux stocks disponibles.', 'Calcul de quantité, ligne choisie, OF lancés et évolution stock/encours.'],
    ['O-GOULOT<br/>Diagnostiquer', 'Identifier la machine limitante ; choisir tampon ou relève.', 'Machine identifiée, données citées et comparaison débit attendu/réel.'],
    ['O-MAINT<br/>Arbitrer', 'Comparer arrêt, coût du préventif et risque de pièce manquante.', 'Cible de préventif, politique de pièces et justification de priorité.'],
    ['O-COORD<br/>Coordonner', 'Relier approvisionnement, production et service client.', 'Explication d\'une dépendance entre décisions de plusieurs rôles.'],
], [.23, .38, .39])
h('PED-01 - Sélection avant publication')
p('Afficher public, objectifs et rôles concernés dans le brouillon du jeu. Chaque objectif doit référencer une notion existante, un indicateur autorisé et au moins une action exécutable dans la partie. Un objectif impossible à travailler est signalé puis remplacé par un objectif compatible ; aucune mécanique fictive n\'est annoncée.')
h('PED-02 - Traduction en mission')
p('Pour chaque objectif, rendre une mission contenant : consigne, données consultables, contraintes, outils, action attendue et question de débrief. Les nombres officiels proviennent du moteur ou du pack, assemblés par code ; conserver la règle des textes IA sans chiffres libres.')
h('PED-03 / PED-04 - Preuve et progression')
p('États pédagogiques : à découvrir, en travail, preuve déposée, évalué. Une preuve contient un diagnostic court, l\'action reliée et une justification. L\'état « évalué » ne signifie pas « acquis » : l\'appréciation du formateur est distincte. La réception d\'un bon KPI ne valide pas automatiquement la compréhension.')
h('PED-05 - Débrief par objectif')
p('Afficher objectif, preuves, décisions, résultats et question associée. Un ancien jeu sans bloc pédagogique reste jouable ; son écran propose seulement les critères et notions disponibles.')
callout('Recette', 'Publier un jeu avec pilotage + production : un objectif de financement doit être refusé ou remplacé ; un objectif d\'approvisionnement doit ouvrir une mission avec une action commander_mp réellement autorisée.')
refs('spec.py : DesignObjective, Design, SimSpec ; design_pipeline.py : played_notions, journey_schema, complete_journey ; ai/prompts/design.journey.md ; draft/draft_screen.gd.')

# 04 ---------------------------------------------------------------------------
page(4, 'KPI : règles exactes et limites',
     'Exigences KPI-01 à KPI-05. Les cibles ci-dessous sont celles du pack usine de référence ; toujours lire la spec du jeu courant.')
table(['KPI', 'Lecture et calcul à conserver', 'Présentation'], [
    ['OTIF', 'factory.report : commandes échues complètes et à temps / commandes échues. En fin de partie, engine calcule la moyenne des valeurs hebdomadaires.', 'Cible usine 95 %. Étiqueter semaine / moyenne de partie. Ne pas remplacer par un ratio cumulé différent.'],
    ['TRS', 'factory_game._snapshot : bons produits / capacité théorique du temps planifié, convention actuelle du jeu. Moyenne des lignes puis moyenne des semaines au bilan.', 'Cible usine 80 %. Montrer aussi disponibilité, performance et qualité quand disponibles.'],
    ['Ruptures matière', 'Somme des jours-ligne arrêtés faute de matière sur toute la partie.', 'Cible 0. Un arrêt de 2 lignes le même jour compte 2 jours-ligne.'],
    ['Trésorerie', 'État cash ; cible générée à partir du départ et de 60 % du gain positif du pilote, avec arrondi du générateur.', 'Afficher montant courant, cible de la spec et évolution. Le solde n\'est pas un bénéfice comptable.'],
    ['Qualité', 'Part de bons calculée sur les sorties contrôlées ; null en absence de production.', 'Indicateur diagnostique, sans inventer une cible globale.'],
    ['Maintenance', 'Pannes, durée d\'arrêt, interventions, attentes de pièces et disponibilité du moteur.', 'Par machine et par ligne. Les pannes évitées sont une estimation, pas une preuve causale individuelle.'],
], [.17, .49, .34])
h('KPI-01 - Une seule définition par indicateur')
p('Réutiliser criteria_verdicts, _series et les vues de factory_game. Exposer une petite métadonnée de KPI : libellé, unité, période, sens de progrès, cible, seuil partiel et formule lisible. Le client formate, sans recréer une seconde règle de verdict.')
h('KPI-02 / KPI-03 - Valeurs absentes et critères')
p('Avant la première simulation ou sans donnée, afficher « Non mesuré » ; ne pas remplacer null par 0. Afficher atteint / partiel / non atteint / sans objet à partir du serveur. Les seuils partiels viennent de spec.criteria, pas d\'une couleur codée dans Godot.')
h('KPI-04 / KPI-05 - Comparaison et attribution')
p('Séparer performance d\'équipe et activité individuelle. Montrer la graine, la difficulté, les aléas imposés et les actions du pilote. Comparer directement des équipes ayant la même spec figée ; sinon afficher leurs écarts à leur propre référence, sans classement brut trompeur.')
refs('factory.py : report ; factory_game.py : _snapshot, _week_kpis, debrief ; engine.py : criteria_verdicts, _series ; generation.py : apply_rules, autopilot_check ; ai/packs/usine.yaml : targets, criteria.')

# 05 ---------------------------------------------------------------------------
page(5, 'Dashboard du formateur',
     'Exigences FOR-01 à FOR-06. Étendre group_screen et la supervision ; ne pas créer une seconde application de pilotage.')
h('FOR-01 - Vue de séance')
table(['Colonne', 'Donnée attendue'], [
    ['Équipe / mode / progression', 'Nom, weekly ou guided ; semaine X/N ou mission X/4 ; date de dernière actualisation.'],
    ['Participants', 'Connectés, absents, rôles occupés et nombre de prêts.'],
    ['Performance', 'OTIF, TRS, ruptures cumulées et trésorerie pour weekly ; indicateurs MODULIA pour guided.'],
    ['À examiner', 'Nombre de crises actives, preuves déposées et objectifs encore à évaluer.'],
    ['Action', 'Ouvrir l\'équipe ; accéder à son journal, ses preuves et son débrief selon les droits.'],
], [.30, .70])
h('FOR-02 - Détail d\'une usine')
p('Conserver les panneaux de supervision existants. Ajouter stock matière + en route + seuil, stock PF + capacité, OF ouverts, commandes clients, cadences attendues/réelles, goulot et état des machines. Afficher flux entrant/sortant par service. Toujours distinguer l\'état courant et les résultats de la dernière semaine calculée.')
h('FOR-03 - Vue pédagogique')
p('Pour chaque objectif : rôles concernés, auteur de la preuve, texte, action liée et appréciation. Proposer les filtres « preuve absente », « à évaluer » et « crise critique ». Ne pas déduire une incompétence d\'une inactivité ou d\'un temps de connexion.')
h('FOR-04 - Commandes de séance')
p('Réutiliser /start, /ready, /pause, /event et /advance. Afficher l\'équipe ciblée avant toute action. Le forçage indique les absents et le passage en pilote. Une pause de l\'avance automatique est libellée comme telle. Le mode guided masque les commandes hebdomadaires incompatibles.')
h('FOR-05 / FOR-06 - Actualisation et débrief')
p('P0 : actualiser l\'agrégat toutes les 5 secondes tant que la vue est visible, avec un bouton manuel ; conserver l\'état affiché si le réseau échoue et montrer sa date. La valeur 5 s est une convention UI configurable. Réutiliser le débrief comparé, en y ajoutant objectifs et preuves sans changer les droits d\'accès existants.')
callout('Recette', 'Deux équipes, une au tour 1 et l\'autre au tour 2 : les bonnes données apparaissent dans chaque ligne. Une commande de crise sur l\'équipe 1 n\'affecte pas l\'équipe 2. Un joueur ne peut pas lire les preuves privées de l\'autre équipe.')
refs('api/routes/groups.py : _view_group, get_group_debrief ; api/routes/lobbies.py : _round, _access ; godot/scenes/group/group_screen.gd ; scenes/common/round_bar.gd ; scenes/tablet/panel_view.gd.')

# 06 ---------------------------------------------------------------------------
page(6, 'Deux modes de scénario explicites',
     'Exigences SCN-01 à SCN-05. Proposer un scénario compréhensible avant de multiplier les variantes.')
table(['Mode', 'Déroulement', 'Source des conséquences'], [
    ['weekly<br/>Simulation', 'Observer, calculer, agir par rôle, se déclarer prêt ; calculer la semaine ; examiner les conséquences.', 'factory / factory_game ; commandes, files, pannes, stocks, coûts et hasard à graine.'],
    ['guided<br/>MODULIA', 'Accueil, décisions A/B/C/D confirmées, bilan. Aucun passage de semaine requis.', 'scenario.outcome / score ; valeurs déterministes du fichier MODULIA.'],
], [.18, .42, .40])
h('SCN-01 - Choix et lisibilité')
p('Afficher le mode et une description dans le brouillon puis dans la session. Un scénario guidé ne peut pas être présenté comme une simulation physique hebdomadaire de ses quatre choix. Conserver les formats historiques tant qu\'ils n\'ont pas été explicitement migrés.')
h('SCN-02 - Modèle de mission réutilisable')
p('Chaque mission contient un ID stable, un objectif existant, une consigne, les documents ou sources de données, des outils, les actions concernées, les contraintes, le mode de progression et une question de débrief. La mission référence les actions du moteur ; elle ne redéfinit ni leurs coûts ni leurs effets.')
h('SCN-03 - Scénario hebdomadaire pilote')
p('<b>« Tenir le service sous tension »</b> : usine, 6 semaines, modules pilotage + production + maintenance, difficulté découverte, seed 7, un produit, deux lignes. Initialiser les valeurs depuis le pack. Définir 3 objectifs : anticiper les matières, protéger le goulot, expliquer l\'OTIF. Utiliser events = rares et le nouveau learning.event_policy = planned_only : lire event_plan en priorité, sinon ne tirer aucun aléa. Ajouter ce branchement dans roll_event ; une spec sans cette politique garde le comportement actuel. Ne pas combiner events = aucun et un event_plan non vide, déjà refusé.')
p('Calendrier : S1 prise en main ; S2 perturbations routières ; S3 stabilisation ; S4 demande exceptionnelle ; S5 stabilisation ; S6 bilan. Associer les missions au temps réellement simulé. Calibrer par exécution du pilote puis d\'une politique passive ; conserver la trace et ajuster uniquement les réglages autorisés si nécessaire.')
h('SCN-04 / SCN-05 - Variantes et garde-fous')
p('L\'IA sélectionne des missions et des crises compatibles avec les modules, les rôles et le pack effectivement généré. Une variante hors mécanique est listée comme non couverte, jamais décrite comme jouable. Les jeux sans missions conservent leur boucle actuelle.')
refs('spec.py : GameParams, SimSpec, Design ; game/design_pipeline.py ; game/generation.py ; api/routes/games.py ; ai/scenarios/modulia.yaml ; ai/packs/usine.yaml.')

# 07 ---------------------------------------------------------------------------
page(7, 'Catalogue de crises scénarisables',
     'Exigences CRI-01 et CRI-02. Les multiplicateurs suivants sont ceux du pack usine de référence ; lire le pack courant pour les variantes générées.')
table(['Crise existante', 'Effet moteur', 'Diagnostic / décision possible'], [
    ['retard_transport', 'delay_risk +0,25 sur les livraisons de matière.', 'Examiner stock et en route ; choisir une offre et une quantité réalisables.'],
    ['hausse_matieres', 'cost x1,10 ; le cost_index augmente durablement.', 'Comparer dépenses et trésorerie ; adapter achats et prochains OF. Ne pas commander au-delà de la place libre.'],
    ['commande_exceptionnelle', 'demand x1,15 pendant la semaine.', 'Comparer demande et débit ; lancer des OF et protéger le goulot.'],
    ['creux_de_demande', 'demand x0,85 pendant la semaine.', 'Limiter prochains lancements et achats ; éviter l\'accumulation.'],
    ['lot_mp_non_conforme', 'nonconform +0,10 à la réception.', 'Constater la quarantaine ; compléter l\'approvisionnement avec les offres disponibles.'],
    ['vague_de_chaleur', 'mtbf x0,70 pendant la semaine.', 'Adapter préventif, pièces et priorités. Le préventif n\'évite pas toute panne.'],
], [.27, .31, .42])
h('CRI-01 - États émergents à scénariser aussi')
p('Une rupture, une panne du goulot, une attente de pièce, une saturation PF et une trésorerie négative sont déjà des conséquences ou états du moteur. Ils deviennent des situations pédagogiques observées, sans ajouter une panne arbitraire à chaque notification. Les lier à leurs faits mesurés et à une mission compatible.')
h('CRI-02 - Déclenchement')
p('P0 : plan fixé par semaine et déclenchement formateur existant. Le plan et les overrides sont journalisés avec acteur, semaine d\'effet et effet appliqué. L\'aléa imposé remplace celui de la semaine selon /event ; ne pas cumuler plusieurs effets tant que le moteur n\'a pas un contrat explicite de combinaison.')
callout('Limite à respecter', 'Le moteur actuel ne propose pas de recrutement, de négociation libre, de routage de tournées, d\'achat de capacité ou d\'arbitrage CO2 dans le pack usine. Ces scénarios exigeraient un contrat et un calcul supplémentaires. Les garder hors livraison initiale.', True)
h('Recette de reproductibilité')
p('Même spec figée, même seed, même suite de décisions et mêmes overrides : mêmes résultats et même chronologie hors horodatages techniques. Une notification ne modifie jamais les stocks. Le pilote doit pouvoir agir avec les mêmes droits métier et contraintes de ressources que le joueur.')
refs('ai/packs/usine.yaml : events, alerts ; factory_game.py : roll_event, advance, _alerts ; factory.py : simulate ; engine.py : force_event ; api/routes/lobbies.py : force_event.')

# 08 ---------------------------------------------------------------------------
page(8, 'Cycle de vie d\'une crise',
     'Exigences CRI-03 à CRI-07. Ajouter une identité persistante ; state.alerts, recalculé et limité, ne remplace pas un historique des crises.')
table(['État', 'Transition autorisée', 'Donnée conservée'], [
    ['annoncée', 'L\'événement prévu est révélé au joueur avant la semaine ciblée.', 'ID d\'instance, événement, semaine d\'effet, services et rôles.'],
    ['active', 'Le moteur applique l\'effet à la simulation ou constate le fait opérationnel.', 'Semaine d\'activation, fait mesuré, sévérité et effets exacts.'],
    ['en_traitement', 'Une décision liée ou un accusé de prise en charge est enregistré.', 'Auteur, décision et justification. La crise peut rester active.'],
    ['résolue', 'La condition de résolution vérifiée par le moteur est satisfaite.', 'Semaine de résolution et résultat ; notification clôturée, historique conservé.'],
    ['remplacée / annulée', 'Le formateur remplace l\'aléa avant son application.', 'Motif et nouvelle instance ; aucun effet non appliqué dans les KPI.'],
], [.22, .43, .35])
h('CRI-03 - Identité et persistance')
p('Stocker les instances sous une racine facultative de lobby.state, par exemple learning.crises. Utiliser un ID d\'occurrence distinct de l\'ID de modèle. Deux ruptures à des semaines différentes restent deux occurrences ; les affichages répétés d\'une même occurrence ne créent pas de doublons.')
h('CRI-04 / CRI-05 - Résolution et causes')
p('Une prise en charge n\'est pas une résolution. Exemple : une commande de matière est « en traitement » ; la rupture est résolue après une simulation confirmant le réapprovisionnement et la fin de la condition. La hausse de coût est résolue comme événement ponctuel après application, mais son effet durable reste indiqué. Une réponse d\'étudiant clôt une tâche pédagogique distincte.')
p('Afficher « événement survenu », « indicateur observé » et « décision liée ». Ne pas affirmer qu\'une décision a causé à elle seule une variation sans calcul démontrant cette causalité.')
h('CRI-06 / CRI-07 - Temps, visibilité et concurrence')
p('P0 conserve l\'annonce avant simulation. Les marqueurs décrivent l\'état de fin de semaine ; aucun faux incident temps réel. Un mode surprise nécessitera une évolution distincte. Modifier état et journal sous le verrou de lobby existant. Un même accusé rejoué est idempotent ; la résolution reste serveur.')
refs('engine.py : alert, finish_alerts (8 alertes visibles au maximum actuellement) ; factory_game.py : _alerts ; api/routes/lobbies.py : _access(lock=True), _broadcast_state ; db/models.py : Lobby.state.')

# 09 ---------------------------------------------------------------------------
page(9, 'Notifications et signes dans le monde',
     'Exigences UX-01 à UX-06. Trois représentations synchronisées de la même crise, avec un seul identifiant serveur.')
table(['Support', 'Comportement demandé'], [
    ['Notification HUD', 'Une fois par changement significatif : titre, service, fait court et bouton Ouvrir. Fermable ; conservée dans l\'historique. Ne pas disparaître avec l\'unique moyen d\'agir.'],
    ['Symbole 3D', 'Icône sur le service concerné ; sur la machine si machine_id est disponible. Sévérité + libellé au survol, compteur si plusieurs crises. Clic : ouverture du dossier dans la tablette.'],
    ['Dossier tablette', 'Contexte, état, fait mesuré, objectif, données à consulter, rôle responsable, actions accessibles et historique des traitements.'],
], [.24, .76])
callout('Exemple de notification', '<b>Approvisionnement - risque de rupture</b><br/>Une perturbation touche les livraisons de matière. Examinez le stock et les commandes en route avant la prochaine simulation.<br/><b>Ouvrir le stock</b> | <b>Voir les offres</b><br/>Les valeurs de couverture et d\'arrivée ne sont ajoutées que si le serveur les expose.')
h('UX-01 / UX-02 - Lisibilité')
p('Information : bleu + symbole d\'information ; attention : orange + avertissement ; critique : rouge + arrêt. Toujours fournir un texte et une forme, sans dépendre de la couleur. Utiliser les jetons de ui_tokens.gd et le thème commun. Pas de clignotement permanent ni de popup à chaque rafraîchissement.')
h('UX-03 / UX-04 - Localisation et droits')
p('Reprendre le mécanisme de sélection et de tablette par département de world.gd. Si le joueur n\'est pas titulaire, ouvrir les données en lecture seule et nommer le rôle habilité. Si l\'objet n\'est pas accessible ou manque, l\'entrée tablette et la notification restent utilisables.')
h('UX-05 - Marqueurs cohérents')
p('Conserver le « ! » existant au-dessus des PNJ pour leurs faits urgents. Le nouveau marqueur de service doit viser le même dossier et ne pas être confondu avec un objectif ou une destination de marche. Réutiliser les icônes locales ; aucun téléchargement au moment de l\'alerte.')
h('UX-06 - Contrôle visuel')
p('Vérifier à 1280 x 720 et 1024 x 600 : aucun recouvrement bloquant, texte lisible, fermeture au clavier, clic sur marqueur et retour au monde. Créer captures de crise annoncée, active et résolue. Le rejeu détaillé de chronologie reste hors périmètre initial.')
refs('godot/scenes/world/world.gd : _refresh_factory, _on_object_clicked, open_tablet ; hud.gd : notice, _on_state_event ; npc.gd : set_briefing ; tablet/tablet.gd : _render_alerts ; common/ui_tokens.gd.')

# 10 ---------------------------------------------------------------------------
page(10, 'Tablette : analyser pour décider',
     'Exigences TAB-01 à TAB-07. Réutiliser GmixTablet et les formulaires du HUD. Une page affiche son utilité, ses données et les actions possibles.')
table(['Espace / outil', 'Question du joueur', 'Décision ou production attendue'], [
    ['Ma mission', 'Que dois-je résoudre et justifier ?', 'Lire objectif, consigne, progression et preuve attendue.'],
    ['Stocks / offres', 'Quand et combien commander ?', 'commander_mp : offre et palettes. Montrer stock, en route, seuil, prix, délai et fiabilité.'],
    ['Lignes / machines', 'Où est la contrainte ? Que lancer ?', 'lancer_of : ligne et lots ; proteger_goulot : aucune, tampon_avant ou releve_pauses.'],
    ['Maintenance', 'Où agir et quelles pièces garder ?', 'preventif : cible par ligne ; priorite_reparation : ordre ; pieces_rechange : cible et quantité.'],
    ['Clients / historique', 'Quel service puis-je tenir ?', 'Examiner retards et produits disponibles ; préparer prochains OF et achats.'],
    ['SurExel', 'Quel besoin, coût ou capacité justifie mon choix ?', 'Calcul libre, copie de données brutes et dépôt d\'un extrait comme preuve. Aucun ordre exécuté par une formule.'],
    ['Carte schématique', 'Quels sites et quels délais ?', 'Comprendre le réseau actuel ; carte en lecture seule. Aucun routage ou barycentre géographique prétendu.'],
    ['PNJ / sources', 'Comment comprendre ce fait ou cette notion ?', 'Explication et diagnostic ; aucune décision moteur déclenchée par le dialogue.'],
], [.24, .30, .46])
h('TAB-01 à TAB-03 - Navigation')
p('Ajouter Ma mission aux jeux hebdomadaires, en complément de l\'onglet MODULIA existant. Conserver départements, KPI et outils. Chaque dossier de crise ouvre le bon objectif et préremplit au plus une proposition ; le joueur confirme toute commande.')
h('TAB-04 / TAB-05 - Actions et erreurs')
p('Nommer le rôle habilité ; appliquer les droits côté serveur. Afficher les refus réels de budget, minimum fournisseur et capacité magasin. Une erreur réseau conserve les saisies. Une action réussie montre quantité, coût et effet attendu selon le message du serveur ; ne pas annoncer une livraison garantie.')
h('TAB-06 / TAB-07 - Import et conservation')
p('Séparer feuilles par mission et tentative ; conserver formules et saisies. Avant de remplacer une feuille non vide, proposer une nouvelle feuille ou confirmer le remplacement. Ne pas tronquer silencieusement un import au-delà des 20 lignes et 6 colonnes actuelles : paginer ou proposer plusieurs feuilles.')
refs('tablet/tablet.gd, basic_tools.gd, surexel.gd, panel_view.gd, world_map.gd ; world/hud.gd : _action_form, _send_action ; factory_game.py : handlers ; api/routes/lobbies.py : module_action.')

# 11 ---------------------------------------------------------------------------
page(11, 'Preuves, évaluation et débrief',
     'Exigences EVA-01 à EVA-07. Collecter les raisonnements sans imposer une nouvelle note automatique opaque.')
h('EVA-01 / EVA-02 - Déposer une preuve')
p('Un joueur dépose pour un objectif : diagnostic (500 caractères maximum), justification (1 000), références d\'actions et, facultativement, un extrait de feuille (20 x 6 cellules maximum). Ces limites sont de nouvelles conventions de produit. Enregistrer auteur, rôle, semaine ou étape, tentative, horodatage serveur et révision.')
p('Distinguer brouillon individuel modifiable et version déposée. Le dépôt est immuable ; une correction crée une révision liée. Conserver l\'action réelle même si le raisonnement est déposé après elle. Une preuve ne provoque pas de calcul opérationnel et ne bloque pas l\'avance d\'une ancienne partie.')
h('EVA-03 - Grille d\'appréciation par défaut')
table(['Axe', '0', '1', '2'], [
    ['Diagnostic', 'Absent / incohérent', 'Partiellement étayé', 'Faits pertinents et problème identifié'],
    ['Analyse', 'Aucun calcul exploitable', 'Calcul incomplet ou limite ignorée', 'Calcul cohérent et hypothèses explicites'],
    ['Décision', 'Sans lien avec le problème', 'Réponse plausible peu justifiée', 'Arbitrage compatible avec contraintes et rôle'],
    ['Réflexion', 'Aucune explication', 'Conséquence décrite', 'Conséquences et alternative discutées'],
], [.19, .22, .25, .34])
p('Grille proposée pour démarrer, facultative et modifiable par le formateur. « Non évalué » est distinct de 0. Afficher les quatre appréciations et le commentaire ; aucune pondération ni conversion sur 100 par défaut. Le barème MODULIA reste indépendant et inchangé.', 'small')
h('EVA-04 / EVA-05 - Équité et confidentialité')
p('Le joueur voit ses dépôts et les retours publiés ; l\'équipe voit les preuves explicitement partagées. Le formateur voit les dépôts de ses équipes. Les notes privées restent hors état public, y compris les événements WebSocket. Ne pas noter automatiquement la vitesse de clic ou le nombre de messages PNJ.')
h('EVA-06 / EVA-07 - Débrief exploitable')
p('Ajouter une section par objectif aux courbes existantes : situation, actions humaines/automatiques, preuves, question, réponse, appréciation et source de notion. Conserver les leçons calculées. Ne pas présenter une hypothèse causale ou une corrélation comme une certitude. Exporter le bilan en JSON/CSV côté serveur, avec droits formateur ; rendu PDF de bilan optionnel ultérieur.')
callout('Recette', 'Un joueur corrige sa preuve après dépôt : deux révisions restent lisibles par le formateur. Une appréciation privée ne figure ni dans GET lobby côté joueur, ni dans le flux public. Un résultat OTIF atteint ne remplit aucune appréciation à la place du formateur.')

# 12 ---------------------------------------------------------------------------
page(12, 'Contrats de données à étendre',
     'Exigences DAT-01 à DAT-05. Noms ci-dessous proposés comme contrat de départ ; Claude peut les ajuster si un équivalent existe, en documentant le mapping.')
h('DAT-01 - Définition facultative dans la spec')
code('''learning: {
  version: 1, mode: "weekly", mission_template: "tenir_service",
  event_policy: "planned_only",
  objectives: [{objective_id: "o1", action_ids: ["commander_mp"],
    evidence_kind: "diagnostic_decision", role_ids: ["<role_existant>"]}],
  missions: [{id: "m_app", objective_ids: ["o1"],
    action_ids: ["commander_mp"], data_sources: ["factory.stocks.mp"],
    tool_ids: ["surexel"], completion: "evidence_submitted"}]
}''')
p('Exemple de structure, pas une spec importable : remplacer les références par les IDs du jeu réel. Garder design.objectives comme source du texte ; éviter des copies divergentes. Valider objectifs, rôles, actions, outils et chemins de données sur listes autorisées. Les outils de base ont un registre explicite distinct de spec.tools.', 'small')
h('DAT-02 - Progression partagée dans lobby.state')
code('''learning: {
  attempt_id: "<id>", revision: 1,
  missions: [{id: "m_app", status: "in_progress"}],
  crises: [{id: "<occurrence>", template_id: "retard_transport",
    status: "announced", effective_week: 2,
    department_ids: ["stock_mp"], action_refs: []}]
}''')
h('DAT-03 - Preuves et appréciations persistantes')
p('Ajouter des tables via Alembic pour les feuilles individuelles, dépôts/révisions et évaluations. Clés : lobby_id, attempt_id, objective_id, author_id ; role_id et semaine/étape figés au dépôt. Ne pas placer les appréciations privées dans lobby.state ou dans la spec envoyée entière aux joueurs. Les extraits déposés sont des copies de preuve, pas des liens vers une feuille encore modifiable.')
h('DAT-04 / DAT-05 - Compatibilité et version')
p('learning absent = comportement historique. Initialiser les nouveaux blocs à la création des nouvelles parties et gérer leur absence en lecture. Garder SimSpec.version à 2 si les ajouts restent facultatifs ; toute rupture exige migration documentée. Pas de migration destructive des sauvegardes. Les contrats de sortie sont typés ; aucun champ métier libre interprété comme du code.')
refs('backend/gmix/game/spec.py ; backend/gmix/db/models.py ; backend/alembic/versions/ ; api/routes/lobbies.py : _view, _broadcast_state ; godot/autoload/session.gd.')

# 13 ---------------------------------------------------------------------------
page(13, 'API, droits et synchronisation',
     'Exigences API-01 à API-07. Étendre /api/v1. Les routes ci-dessous sont à créer ; elles ne sont pas annoncées comme existantes.')
table(['Route proposée', 'Contrat et droits'], [
    ['GET /lobbies/{id}/learning', 'Missions, progression et crises ; vue filtrée par membre, équipe et formateur. Aucun corrigé anticipé.'],
    ['POST /lobbies/{id}/evidence', 'Membre : objectif, diagnostic, justification, action_refs et extrait facultatif. Auteur fixé par le serveur. Renvoie dépôt et révision.'],
    ['GET /lobbies/{id}/evidence', 'Retourne uniquement les preuves autorisées pour l\'acteur. Filtre objectif/mission ; pagination.'],
    ['PUT /lobbies/{id}/evaluations/{evidence_id}', 'Formateur du lobby ou admin : quatre appréciations facultatives, commentaire, published. Révision optimiste.'],
    ['GET/PUT /lobbies/{id}/worksheets/{sheet_id}', 'Feuille personnelle du membre ; cellules texte, mission, revision. Autrui ne la lit qu\'à travers un dépôt partagé autorisé.'],
    ['POST /lobbies/{id}/crises/{crisis_id}/ack', 'Membre habilité : prise en charge et référence de décision facultative. Aucun changement physique.'],
    ['GET /groups/{id}/dashboard', 'Formateur du groupe ou admin : agrégat de ses équipes, progression, KPI, alertes et preuves à évaluer.'],
], [.45, .55])
h('API-01 / API-02 - Réemploi des mutations')
p('Toutes les décisions d\'usine et de MODULIA continuent à passer par POST /lobbies/{id}/actions. Réutiliser /event pour le déclenchement. Étendre start/advance/actions pour les nouveaux états ; ne pas créer des endpoints qui recalculent autrement les mêmes KPI.')
h('API-03 / API-04 - Concurrence et erreurs')
p('Utiliser l\'accès et les verrous existants. expected_revision + clé d\'idempotence pour dépôt, feuille et prise en charge. 409 si révision périmée ; 422 pour référence invalide ; 403 ou 404 suivant le modèle d\'accès actuel. Deux validations simultanées de mission ne créent qu\'une transition.')
h('API-05 à API-07 - Événements et dégradation')
p('Ne diffuser que les progressions publiques dans les événements du lobby. Une évaluation privée ne doit pas entrer dans gmix.game.events diffusé à tous. Après écriture, retourner immédiatement la vue autorisée à l\'auteur ; les autres clients rechargent via le canal existant ou un polling de secours. L\'échec de l\'IA de dialogue ne bloque ni preuve, ni décision, ni tour.')
refs('backend/gmix/api/routes/lobbies.py : _access, _apply, module_action ; groups.py : _access ; api/ws.py ; messaging/topics.py ; godot/autoload/realtime.gd ; session.gd ; api_client.gd.')

# 14 ---------------------------------------------------------------------------
page(14, 'Achever MODULIA sans changer son barème',
     'Exigences MOD-01 à MOD-07. Le fichier scenario.py et l\'onglet Mission existent déjà ; vérifier leur version au moment d\'implémenter.')
h('MOD-01 / MOD-02 - Isoler le mode guidé')
p('Pour les nouveaux jeux MODULIA, create_scenario_game renseigne learning.mode = guided. Dans ce mode : masquer et refuser côté serveur /advance, /ready et les actions d\'usine sans lien avec le scénario ; conserver observation 3D et documents. Les aléas hebdomadaires ne sont pas tirés. Les dialogues IA sont désactivés par défaut, conformément au pilote sans IA en partie ; des faits pré-écrits peuvent être affichés.')
p('À la dernière confirmation, terminer la tentative et rendre le bilan consultable au joueur sans simuler quatre semaines. Synchroniser statut moteur et statut du lobby dans une fonction partagée avec les routes. Les anciennes parties sans learning gardent leur comportement historique.')
h('MOD-03 - Rejouer avec traçabilité')
p('En mode guided nouveau, le formateur crée une nouvelle tentative/lobby avec la même spec et la même seed via une action explicite. L\'ancien bilan, les preuves et les feuilles restent consultables ; la nouvelle tentative part vide. Le joueur peut demander de rejouer. Ne pas effacer les évaluations pour remettre la scène à zéro. L\'ancien rejouer de scenario.act reste compatible pour les parties historiques.')
h('MOD-04 / MOD-05 - Carte et calculs')
p('Les documents de mission restent accessibles sans objet papier 3D. Afficher le site choisi et ses coordonnées. Une carte géographique avec marqueur est une amélioration secondaire : la carte réseau actuelle est schématique. Les formules SurExel aident l\'étudiant ; le moteur conserve l\'arrondi inférieur, les plafonds et les coûts du PDF d\'origine.')
table(['Choix de référence', 'Production / OTIF', 'Score / coût'], [
    ['A1 B3 C2 D4', '17 500 / 97 %', '100 / 656 300 EUR'],
    ['A4 B2 C1 D1', '12 406 / 70 %', '21 / 581 748 EUR'],
    ['A2 B4 C4 D3', '17 500 / 99 %', '77 / 655 700 EUR'],
    ['A1 B2 C4 D4', '17 072 / 97 %', '78 / 629 076 EUR'],
], [.34, .31, .35])
h('MOD-06 / MOD-07 - Corrigé et évaluation')
p('Conserver notes/commentaires dans le YAML serveur, hors spec publique. Tester aussi les 256 combinaisons. Le score fixe MODULIA et son évaluation humaine supplémentaire restent affichés séparément ; ne pas renoter automatiquement les cellules. La qualité d\'un choix est commentée dans le contexte des décisions précédentes.')
refs('ai/scenarios/modulia.yaml ; game/scenario.py ; tools/create_scenario_game.py ; tests/test_scenario.py ; tablet/scenario_view.gd ; tools/scenario_check/ ; MODULIA_Scenario_Demo_V02 (1).pdf.')

# 15 ---------------------------------------------------------------------------
page(15, 'Ordre de réalisation pour Claude',
     'Exigences LIV-01 à LIV-04. Réaliser des lots vérifiables. Ne pas commencer par refaire tous les écrans ou tous les assets.')
table(['Lot / dépendance', 'Travail concret', 'Condition de sortie'], [
    ['L0 - état initial', 'Relire code et diffs ; exécuter les contrôles pertinents ; relever manques et références d\'actions.', 'Inventaire présent / partiel / absent et échecs antérieurs identifiés.'],
    ['L1 - contrat<br/>après L0', 'PED, DAT : missions facultatives, références validées, modes et modèles de preuve.', 'Anciennes specs chargeables ; nouvelles références invalides refusées.'],
    ['L2 - tranche jouable<br/>après L1', 'Une mission approvisionnement : données, commande réelle, justification, dépôt et débrief minimal.', 'Un joueur termine mission > décision > conséquence > preuve, avec un formateur qui la lit.'],
    ['L3 - crises<br/>après L2', 'CRI, UX : plan S2, cycle persistant, notification, marqueur, dossier et prise en charge.', 'Une occurrence est suivie sans doublons ; réponse et résolution restent distinctes.'],
    ['L4 - outils / preuves<br/>après L2', 'TAB, EVA : feuilles persistantes, import sans perte, révisions, appréciations et export.', 'Reconnecter retrouve calculs ; une correction conserve l\'ancienne preuve.'],
    ['L5 - dashboard<br/>après L3-L4', 'FOR, KPI, API : agrégat groupe, détail d\'usine, droits et vue pédagogique.', 'Deux équipes isolées ; données lisibles et actions bien ciblées.'],
    ['L6 - MODULIA<br/>après L1, L4', 'MOD : guided isolé, fin explicite, nouvelle tentative, barème préservé.', 'Accueil > A/B/C/D > bilan sans semaines ; quatre cas de référence identiques.'],
    ['L7 - généralisation<br/>après L3-L6', 'Brancher conception et brouillon ; 3 objectifs du pilote, seconde variante de crise ; débrief comparé.', 'Deux variantes issues de données, sans conditions sur le nom du scénario dans la tablette générique.'],
], [.20, .46, .34])
h('LIV-01 / LIV-02 - Portée et complétude')
p('Les lots L0 à L7 constituent le périmètre de ce cahier. Animations de rejeu, carte géographique, objets papier et nouveaux moteurs métier sont secondaires. Livrer d\'abord L2 utilisable, puis poursuivre les lots restants ; ne pas déclarer le projet terminé à la première tranche.')
h('LIV-03 / LIV-04 - Livraison de chaque lot')
p('Fournir fichiers modifiés, comportement obtenu, tests exécutés, limites et captures si interface. Mettre à jour la documentation active appropriée, avec un lien depuis le README si utile ; éviter d\'inscrire une nouvelle organisation dans l\'ancien AGENTS.md archivé. Aucun push, merge ou déploiement n\'est demandé par ce document.')

# 16 ---------------------------------------------------------------------------
page(16, 'Recette fonctionnelle et non-régression',
     'Exigences REC-01 à REC-18. Chaque contrôle doit produire une preuve ; un écran statique ou un test de mock ne suffit pas pour certifier une partie complète.')
table(['Test', 'Scénario de vérification', 'Résultat attendu'], [
    ['REC-01', 'Charger une ancienne spec sans learning.', 'Même génération, règles, actions et résultats qu\'avant.'],
    ['REC-02', 'Choisir un objectif lié à une action absente.', 'Refus explicite ou repli compatible documenté.'],
    ['REC-03', 'Joueur achats tente une action maintenance.', 'Refus serveur et interface expliquant le rôle habilité.'],
    ['REC-04', 'Commander au-dessus du budget ou de la place libre.', 'Refus réel ; aucune mutation de stock ou de journal de succès.'],
    ['REC-05', 'Déclencher retard_transport sur équipe 1 en S2.', 'Une occurrence, bonne semaine, équipe 2 inchangée.'],
    ['REC-06', 'Recharger trois fois l\'état d\'une crise.', 'Pas de notification ou d\'occurrence dupliquée.'],
    ['REC-07', 'Prendre en charge une rupture avant réception.', 'En traitement ; résolution seulement après contrôle moteur.'],
    ['REC-08', 'Lire la première semaine non simulée.', 'KPI non mesuré et unité/période explicites ; pas de faux 0.'],
    ['REC-09', 'Comparer séries cumulées et bilan.', 'Même définition de moyenne, somme et cible.'],
    ['REC-10', 'Saisir formule, fermer puis reconnecter.', 'Feuille retrouvée ; import protégé ; aucune troncature muette.'],
    ['REC-11', 'Deux dépôts portant la même clé d\'idempotence.', 'Une seule révision ; conflit si contenu incompatible.'],
    ['REC-12', 'Publier une appréciation ; tenter de lire celle d\'autrui.', 'Accès filtré ; aucune fuite par état ou événement public.'],
    ['REC-13', 'Répéter spec, seed, actions et overrides.', 'Résultats identiques hors métadonnées d\'horodatage.'],
    ['REC-14', 'Jouer guided puis demander une avance de semaine.', 'Refus serveur ; aucune simulation cachée.'],
    ['REC-15', 'MODULIA : 4 cas + 256 combinaisons + double clic.', 'Calculs préservés, choix verrouillés une seule fois, score borné.'],
    ['REC-16', 'Bilan guided puis nouvelle tentative.', 'Fin visible ; ancien bilan conservé ; nouvel état vierge.'],
    ['REC-17', 'Couper IA / réseau pendant saisie ou dialogue.', 'Décisions hors IA utilisables ; saisies conservées ; erreur visible.'],
    ['REC-18', 'Deux joueurs et un formateur, tailles d\'écran prévues.', 'Parcours complet, droits et synchronisation ; captures examinées.'],
], [.15, .43, .42])
p('Les tests unitaires doivent exercer règles et contrats ; les tests d\'intégration doivent exercer API, base et isolation. Étendre les parcours Godot existants pour le vrai clic et le formulaire réel. Comparer le pilote et une politique passive sur la même spec ; conserver leurs rapports pour le calibrage.', 'small')

# 17 ---------------------------------------------------------------------------
page(17, 'Commandes, références et instruction finale',
     'Depuis la racine G_MIX_finale. Les commandes sont des points de départ vérifiés dans les scripts ; ne pas les présenter comme exécutées par ce document.')
h('Contrôles locaux macOS')
code('''# Depuis backend/ : tests ciblés existants
.venv/bin/python -m pytest -q tests/test_scenario.py \\
  tests/test_factory_game.py tests/test_engine.py
# Depuis backend/ : règles de style, puis suite hors intégration
.venv/bin/python -m ruff check gmix tests
.venv/bin/python -m pytest -q
# Depuis la racine : imports et contrôle Godot
godot --headless --path godot --editor --import --quit
godot --headless --path godot --script res://tools/check_project.gd
# Démarrage de la pile locale, sans ouvrir le client
./scripts/start.sh --no-game
# Client de jeu, dans un autre terminal
godot --path godot -- --api=http://127.0.0.1:8000''')
p('Adapter les dépendances à l\'environnement déjà installé. Les tests marqués integration exigent la pile de services et parfois Ollama. Un contrôle non exécuté doit rester « non exécuté ». Ne pas afficher les mots de passe ou jetons dans les rapports.', 'small')
h('Contrôles de parcours existants')
p('Sur Windows, scripts/test.ps1 -Integration, scripts/godot.ps1 -Flow -NoLlm -Pack usine et -Tour -Snapshot sont les points d\'entrée documentés. Sur macOS, adapter les lanceurs à leurs commandes Godot sous-jacentes ; ne pas supposer que PowerShell est installé. Le contrôle MODULIA existant est godot/scenes/tools/scenario_check/scenario_check.tscn ; lire son en-tête avant lancement.')
h('Instruction à transmettre avec ce PDF')
callout('Mandat exécutable', 'Claude, mets en œuvre ce cahier dans G_MIX_finale. Commence par L0 et confirme les écarts du code actuel. Applique les choix de départ et les exigences identifiées, puis réalise L1 à L7 en conservant les changements locaux. Réutilise les composants existants, garde les règles officielles côté serveur et protège les vues privées. Ne refais pas le générateur ni les assets sans nécessité. Valide chaque lot et termine par une partie réelle avec joueur et formateur, des captures inspectées et les tests de recette. Signale précisément les limites et les contrôles non exécutés.')
h('Références et statut du document')
p('Sources : fichiers locaux cités à chaque page ; README.md ; docs/architecture.md ; docs/game-design.md ; docs/cahier-des-attentes.md ; docs/decisions/0013-annexe-contrats.md ; integrations/amine/README.md ; docs/business_game/README.md ; scénario MODULIA et ses tests. Les seuils et montants existants sont des conventions du jeu, pas des données industrielles universelles.', 'small')
p('Ce PDF exprime des exigences nouvelles et un état observé au 08/12/2026. Il ne certifie pas leur implémentation. Les appellations de contrats proposées doivent être rapprochées des structures présentes au démarrage. La note pédagogique définitive et ses pondérations restent configurables par le formateur.', 'small')


class NumberedCanvas(canvas.Canvas):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self._saved = []

    def showPage(self):
        self._saved.append(dict(self.__dict__))
        self._startPage()

    def save(self):
        total = len(self._saved)
        for saved in self._saved:
            self.__dict__.update(saved)
            self.saveState()
            self.setStrokeColor(LINE)
            self.line(44, H - 35, W - 44, H - 35)
            self.setFont('InterBold', 8)
            self.setFillColor(NAVY)
            self.drawString(44, H - 26, 'G-MIX  /  EXPÉRIENCE DE JEU ET PÉDAGOGIE')
            self.setFont('Inter', 7.6)
            self.setFillColor(MUTED)
            self.drawRightString(W - 44, H - 26, 'MANDAT POUR CLAUDE')
            self.line(44, 37, W - 44, 37)
            self.drawString(44, 24, 'Version 1.0  |  08.12.2026  |  Exigences à implémenter')
            self.drawRightString(W - 44, 24, f'{self._pageNumber:02d} / {total:02d}')
            self.restoreState()
            super().showPage()
        super().save()


OUT.parent.mkdir(parents=True, exist_ok=True)
doc = SimpleDocTemplate(str(OUT), pagesize=A4, rightMargin=44, leftMargin=44,
                        topMargin=53, bottomMargin=51,
                        title='G-MIX - Exigences de jeu pédagogique pour Claude',
                        author='G-MIX - Cahier de réalisation',
                        subject='Objectifs, KPI, scénarios de crise, tablette, dashboard et recette')
doc.build(story, canvasmaker=NumberedCanvas)
print(OUT)
print(f'{len(sections)} sections prévues')
