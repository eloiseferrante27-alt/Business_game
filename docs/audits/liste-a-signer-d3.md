**Signée par délégation de l'utilisateur, le 2026-12-08, sur vérification de game-designer (audit D3 : 49 points
conformes, 0 bloquant).**

# Audit D3 : finance d'entreprise et valeurs de T4, T5, T7 (exigence n° 1)
Audit d'exactitude final du second domaine (ADR 0013, l. 284 ; annexe 0013 § 10, « D3 »). Partie sans modèle, relue
par game-designer le 2026-12-07, jeux relancés le 2026-12-08. Pack `finance_entreprise` (sha256
651ece0ae47a6535b8c128a1ce6eba3f0534efb675183599c61b98d2c10e17db, copie de travail du 08/12, quatrième passe), pack `usine` (sha256
b87c6d37bffd077139a5856eb204fcdc6076a5a7622ebb6d8a4fdee9b0a6f35b, commit 8c7bffd),
code du commit 8c7bffd (08/12/2026) plus copie de travail (D3-7, D3-11, D3-12, D3-13, D3-14, fact-check). Conventions de calcul : `finance-entreprise-conventions.md`
(D1). Protocole des jeux conçus par l'IA : `protocole-jeux-ia.md` (version 1).

**État au 2026-12-08 (quatrième passe) : signée par délégation.** 49 points conformes (§ 1 et § 5). Défauts levés et
vérifiés : D3-1 à D3-6, D3-8 à D3-15 ; D3-7 et D3-16 restent ouverts, non bloquants (§ 6). Mesures de la quatrième
passe : § 10. `ai/domains.yaml` : `finance-entreprise: audit: signe`.

Statuts : `source` = fiche du corpus `knowledge/finance-entreprise/` (ligne « > Source : ») ou texte officiel relu ;
`calibre` = choix de jeu, dit comme tel au joueur (« l'autorisation de cette banque », « la condition de ce
contrat », « dossier fictif »), jamais comme une donnée réelle ; `exemple` = valeur du cahier (pack usine).

## 1. Valeurs de la finance montrées au joueur

| N° | Valeur (pack) | Montrée où | Statut | Source vérifiée ou raison du choix (date) | Verdict |
|---|---|---|---|---|---|
| 1 | Délai clients 30 / 45 / 60 j (`finance.delai_clients`) | règle `ventes_a_credit`, profils | source | L441-10, I : 30 j après réception (supplétif), 60 j après facture (plafond) ; relu le 2026-12-07 (§ 2). 45 = valeur de jeu proche du DSO de 42 j (Bulletin BdF 266/5, 2025) | conforme |
| 2 | Délai fournisseurs 45 / 45 / 30 j | règle `ventes_a_credit` | source | 45 sous le DPO de 50 j (ODP 2025, exercice 2024) ; 30 = supplétif L441-10 | conforme |
| 3 | Part des factures en retard 0,3 / 0,5 / 0,6 | profils, fragments | calibre | ordre de grandeur : 47 % des entreprises paient sans retard (ODP 2025, p. 7) ; transposition dite dans la note | conforme |
| 4 | Durée d'un retard 2 / 2 / 5 semaines | règle `relance` | calibre | 13,4 j de retard moyen fin 2025 ; 8,6 % de « grands retards » > 30 j (ODP 2025, p. 7) | conforme |
| 5 | Un client, un produit | partie | calibre | lisibilité (une créance par semaine) | conforme |
| 6 | Découvert autorisé 0,5 / 0,5 / 0,25 semaine de CA | règle `decouvert`, banquier | calibre | aucun plafond publié (fiches 425 A, Stat Info lus) ; dit comme l'autorisation de cette entreprise | conforme |
| 7 | Taux du découvert 4,95 % nominal | banquier, agios | source | BdF Stat Info sept. 2026 (mis à jour le 12/11/2026), découverts 5,07 % en juillet 2026 ; 52 x (1,0507^(1/52) - 1) = 4,948 % recalculé | conforme |
| 8 | Crédit de trésorerie 3,83 % nominal | offre `ct` | source | même Stat Info, trésorerie échéancée 3,90 % (juillet 2026) -> 3,827 % recalculé | conforme |
| 9 | Prêt d'équipement 3,72 % nominal | offre `equipement` | source | même Stat Info, équipement 3,79 % (juillet 2026) -> 3,721 % recalculé | conforme |
| 10 | Plafond du crédit de trésorerie 3 semaines de CA | offre `ct` | calibre | aucun plafond publié ; offre de cette banque | conforme |
| 11 | Durée du crédit de trésorerie 12 semaines | offre `ct` | source | fiche 425 A : « de quelques jours à plusieurs mois » | conforme |
| 12 | Durée du prêt d'équipement 260 semaines | offre `equipement` | calibre | calée sur la vie du dossier ; durées d'usage BOFiP « à vérifier » (texte non lu) | conforme |
| 13 | Escompte de règlement 1 % | action `proposer_escompte` | calibre | taux contractuel, aucun taux institutionnel (recherche du 30/11) ; 1 % pour 42 j = 0,01/0,99 x 365/42 = 8,78 % l'an recalculé | conforme |
| 14 | Coût d'affacturage 1,5 % | action `affacturer` | source | CCI Paris IdF (08/07/2026) 0,5 à 2,5 % ; €STR 2,443 % (BCE, 30/11/2026) + 2,5 pts ; 1 % + 4,94 % x 42/365 = 1,57 % recalculé | conforme |
| 15 | Coût d'une relance 15 €, effet « payée la semaine de la relance » | action, règle `relance` | calibre | coût interne et règle de jeu, dits comme tels ; savoir-faire ROME M1203 (522243) | conforme |
| 16 | Pénalités 12,40 % l'an, base 365 | règle `penalites` | source | L441-10, II relu (§ 2) ; F23211 « Vérifié le 07 août 2026 » relue le 2026-12-07 : BCE 2,40 % au 1er juillet, 12,40 % ; 33 800 x 0,124 x 14/365 = 160,76 € recalculé. **Échéance : 31/12/2026** | conforme |
| 17 | Indemnité forfaitaire 40 € | règle `penalites` | source | D441-5 relu le 2026-12-07 (§ 2) | conforme |
| 18 | Taux d'actualisation 8 % | VAN des dossiers | calibre | taux de la direction (OQLF) ; entre la dette 3,72 % et le coût des fonds propres 9,2 % (BdF Bloc-notes n° 32, 2017) | conforme |
| 19 | Dossiers : capex 15 000 et 12 000 € par ligne, 5 ans | tableau `dossiers` | calibre | dossiers fictifs (recherche du 30/11 : aucune source publique) | conforme |
| 20 | Flux du dossier soudage 5 000 € par an et par ligne | tableau, débrief | calibre | mesure refaite le 07/12 après la correction de la variation de stock : équilibré 8 798 à 22 630 € pour 2 lignes (10 000 € au dossier), découverte 2 808 à 7 800 €, expert jusqu'à 54 569 € (§ 4) ; note du pack mise à jour le 08/12 | corrigé, vérifié (D3-4) |
| 21 | Flux du dossier découpe 4 000 € par an et par ligne | tableau, débrief | calibre | piège du goulot ; mesuré 2 865 à 7 160 € pour 2 lignes ; note corrigée le 07/12 (« bien plus faible », pas « nul ») | conforme |
| 22 | Durée de partie 10 à 12 semaines | partie | calibre | premier encaissement en semaine 6, 8 ou 10 | conforme |
| 23 | Trésorerie initiale 2,5 / 3 / 2,5 semaines | partie | calibre | jouabilité (passif en échec) ; découverte 3 -> 2,5 le 08/12 (D3-11), note `pilotage.tresorerie_initiale_semaines` | conforme |
| 24 | Cibles : trésorerie nette (0,6), DSO max(délai + 13 j, pilote), coût du pilote, 0 jour sans matière | règle `objectifs` | calibre | calées sur le pilote, mesure du 30/11 (12/12, 11/12, 5/12 ; passif 0/12) ; DSO suivant le pilote : D3-13, codé (generation.py l. 191) et mesuré le 08/12 (§ 10) | conforme |
| 25 | Jours calendaires 365, hors taxe, taux / 52 | règles, libellés « DSO (jours calendaires) » | source | D1 : L441-10 ; R314-2 (Code de la consommation) ; directive 2011/7/UE | conforme |
| 26 | Libellé « Coût net du financement » | bandeau, objectifs | décision D3 | **gardé** : le passage à « frais financiers » demandait de relire le classement PCG de la commission d'affacturage et des pénalités ; la fiche PCG du corpus ne couvre que 661, 665, 765 (PDF ANC 2026 non lisible ici). « Frais financiers » refusé tant que ce n'est pas relu | conforme |
| 27 | 12 notions finance (textes) | aide, débrief | source | chacune avec sa fiche ; `delais_de_paiement` et `penalites_de_retard` relues mot pour mot face à L441-10 le 2026-12-07 ; `credit_court_terme` « moins cher que le découvert » : vrai aux dates lues (3,68 / 3,90 % contre 4,64 / 5,07 %, avril et juillet 2026) | conforme |
| 28 | Alertes `overdraft_near` (80 %), `payables_held`, `receivable_late`, `payables_due` | alertes | calibre / source | 80 % indicatif ; L441-10 ; ROME M1203 | conforme |
| 29 | Aléas : acier + 10 %, demande ± 15 %, + 30 points de retard | annonces | calibre | `pilotage.effets_aleas` de l'usine : ampleurs indicatives, non sourcées | conforme |
| 30 | Direction financière dans le hall, banque à 5 km | monde | calibre / source | U3 = A (28/11) ; ROME M1205 ; agence locale indicative | conforme |
| 31 | Rôles finance (7 intitulés) | rôles | source | ROME v62 (19/10/2026), open data lue le 2026-11-28 ; découpage des actions `calibre` | conforme |
| 32 | VAN des dossiers (9 927,10 € et 7 941,68 € à 2 lignes) | tableau, Julien, débrief | source | recalculée à la main (§ 4), écart 0,00 € | conforme |
| 33 | « Sans joueur : » des modules `credit_clients` et `financement`, règle `pilote_automatique` | aide, carte des rôles (game_text.gd l. 560) | - | **faux face au code** (D3-1) | corrigé, vérifié le 2026-12-08 : pack l. 772-825 = finance.pilot ; textes relus dans les jeux F01-F04 |
| 34 | Julien : « Frais financiers nets cumulés » | dialogue (fait du moteur) | - | contredit le n° 26 et l'annexe 0013 § 4 bis, point 3 (D3-2) | corrigé, vérifié le 2026-12-08 : factory_game.py l. 1517 « Coût net du financement cumulé » |
| 35 | Banquier : « à 3,83 % par an » | dialogue (fait du moteur) | - | sans « nominal » : contredit D1 § 3 et le commentaire du département `banque` (D3-3) | corrigé, vérifié le 2026-12-08 : l. 1532 « à un taux nominal de 3,83 % par an » |

## 2. Délais légaux relus le 2026-12-07
Légifrance refuse la lecture automatique : texte lu dans la reprise de codes.droit.org
(https://codes.droit.org/payloads/Code%20de%20commerce.xml, attribut `lastup="2026-11-29"`, téléchargé le 2026-12-07).
- L441-10 (LEGIARTI000038414392, `etat="VIGUEUR"`, ordonnance n° 2019-359) : I, « ne peut dépasser trente jours après la
  date de réception des marchandises », « ne peut dépasser soixante jours après la date d'émission de la facture »,
  « quarante-cinq jours fin de mois » par dérogation stipulée ; II, taux « appliqué par la Banque centrale européenne à
  son opération de refinancement la plus récente majoré de 10 points », plancher « trois fois le taux d'intérêt
  légal », taux du 1er janvier pour le 1er semestre et du 1er juillet pour le second, pénalités « exigibles sans qu'un
  rappel soit nécessaire ». Identique à la fiche du corpus et aux notions.
- D441-5 (LEGIARTI000043197457, en vigueur, décret n° 2021-211) : « fixé à 40 euros ».
- service-public.gouv.fr F23211, relue le 2026-12-07 (« Vérifié le 07 août 2026 ») : 2,40 % au 1er juillet 2026,
  12,40 % ; 2,15 % et 12,15 % au 1er semestre ; plancher 8,25 % (3 x 2,75 %, taux légal professionnel du 2e semestre
  2026 selon la fiche du corpus ; la page ne date pas ce plancher, non montré au joueur) ; 40 €.

## 3. Chiffres datés
| Chiffre | Valeur | Période des données | Publication | Lu le |
|---|---|---|---|---|
| DSO moyen | 42 j de CA | exercice 2025 | Bulletin BdF 266/5, sept.-oct. 2026, p. 2 | corpus (D2) |
| DSO / DPO industrie manufacturière | 43,9 / 50,9 j | 2025 | même Bulletin, tableau T2 | corpus (D2) |
| DPO moyen | 50 j d'achats | exercice 2024 | ODP, rapport annuel 2025 (24/09/2026), p. 7 | 2026-11-24 |
| Retard moyen ; sans retard ; grands retards | 13,4 j ; 47 % ; 8,6 % | fin 2025 | ODP 2025, p. 7 | 2026-11-24 |
| Découverts ; trésorerie échéancée ; équipement | 5,07 ; 3,90 ; 3,79 % (actuariels) | juillet 2026 | BdF Stat Info sept. 2026, mis à jour le 12/11/2026 | 2026-11 (D2) |
| €STR | 2,443 % | page du 30/11/2026 | BCE | 2026-11-30 |
| Taux BCE de refinancement | 2,40 % | au 01/07/2026 | F23211 (vérifiée le 07/08/2026) | 2026-12-07 |
| Coût des fonds propres (repère) | 9,2 % | fin juin 2017 | BdF Bloc-notes Éco n° 32 | corpus |
Base BdF 360 j et TTC, jeu 365 j et HT : écart de 1,4 % dit au débrief (D1 § 1). Les taux BdF sont ceux de juillet ;
des données plus récentes ont pu paraître (non relues) : à relire avec le taux BCE de janvier 2027.

## 4. VAN recalculée à la main (spec `generate`, sans modèle)
Partie : `finance_entreprise`, équilibré, graine 5, 12 semaines, 2 lignes. `spec.finance` : taux 0,08 ; soudage capex
30 000 €, flux 10 000 €/an, 5 ans, résiduel 0 ; découpe 24 000 €, 8 000 €/an.
- Facteurs : 1,08^1..5 = 1,08 ; 1,1664 ; 1,259712 ; 1,36048896 ; 1,4693280768. Soudage : 9 259,26 + 8 573,39 + 7 938,32
  + 7 350,30 + 6 805,83 = 39 927,10 ; VAN = 39 927,10 - 30 000 = **9 927,10 €**. Annuité (1 - 1,08^-5)/0,08 = 3,99271.
  Découpe : 8 000 x 3,99271004 - 24 000 = **7 941,68 €**.
- Moteur : `finance.npv` = 9 927,100371 et 7 941,680297 ; vue `finance.dossiers` 9 927,1 et 7 941,68 ; Julien « VAN de
  9 927 € à 8 % » ; débrief `npv_planned` 9 927,1. **Écart 0,00 €** (critère : 0,01 €).
- Débrief, soudage investi en semaine 2 : « flux de 30 950 € par an, VAN de 93 576 € (prévue : 9 927 €) ». À la main
  sur le flux affiché : 30 950 x 3,99271 - 30 000 = 93 574 € ; le moteur calcule sur le flux non arrondi (écart 2 €,
  remarque non bloquante : afficher la VAN du flux arrondi ou dire « environ »).
- Flux mesurés, graines 5 à 8 (même partie) : soudage 30 950, 45 469, 31 382, 29 515 € par an (VAN 93 576 à
  151 544 €) ; découpe 2 865, 2 865, 2 870, 7 160 € (VAN -12 560, -12 560, -12 539, +4 589 €).

## 5. Valeurs de T4, T5, T7 (pack usine) : provenance
| N° | Valeurs | Statut | Provenance | Verdict |
|---|---|---|---|---|
| 36 | Fournisseurs 3 à 8, ajoutés au profil (`limites.fournisseurs`, `fournisseur.supplementaires`) | calibre | règle de jeu, aucun nombre nouveau | conforme |
| 37 | Profils rapide / standard / économique (1, 3, 5 j ; 97, 95, 85 % ; x 1,12, 1, 0,88) | calibre | standard = cahier ; écarts indicatifs, arbitrage écrit | conforme |
| 38 | Clients 1 à 4, parts égales (`client.partage_demande`) | calibre | règle de jeu ; écart à Pareto dit (wikipedia-fr-principe-de-pareto) ; quai mesuré le 27/11 | conforme |
| 39 | Types de machine par opération | calibre | 4 machines du cahier, goulot gardé au rang 3 | conforme |
| 40 | Agrandissement du hall 0 à 12 m | calibre | placeur à graine, sans effet de calcul | conforme |
| 41 | Bâtiments 1 à 3, cellule de 4 m | calibre | INRS ED 949 et ED 6350 (3,70 m) ; passage piéton « à vérifier » écrit | conforme |
| 42 | Tailles et pièces des archétypes | calibre | `campus.tailles_batiments` (INRS ED 6350 § 4.4) | conforme |
| 43 | Zonage : 5 `together`, 1 `apart`, 1 `max_walk_m` 150 m | calibre | chaque règle a sa note ; `apart` = transposition INRS ED 6350, dite telle | conforme |
| 44 | Marche 75 m/min | calibre | Bohannon 1997 (76 à 88 m/min), choix prudent dit | conforme |
| 45 | Chariot 100 m/min ; manutention 1 min par palette | calibre | non sourcés, dits indicatifs ; R4323-51 sans chiffre | conforme |
| 46 | Rôles de l'usine (10 appellations, plan à 5) | source / calibre | ROME v62 lu le 27/11/2026 ; préventif / réparations : choix de jeu dit | conforme |
| 47 | `pf_min` 1 jour de demande, par produit (report de T4b) | calibre | **gardé `calibre`** : règle du pilote, sans source de stock de sécurité PF ; mesures du 05/11 et du 27/11 | conforme |
| 48 | Plafond PF 20 x max(lignes, 2) / 2 (report de T4b) | exemple + règle | **gardé** : 20 = cahier (`exemple`) ; 30 à 3 lignes = même couverture en jours (loi de Little), règle écrite dans la note | conforme |
| 49 | Vitesse route 70 km/h, distances 250 / 800 / 1 300 km | calibre | indicatifs ; 9 h de conduite : règlement 561/2006 lu par l'OPPBTP, EUR-Lex « à vérifier » (hors T4-T7, ADR 0009) | conforme |

## 6. Points à corriger
| N° | Défaut, preuve | Correction proposée | Propriétaire | Bloquant |
|---|---|---|---|---|
| D3-1 | Textes « Sans joueur » faux. `finance.pilot` (finance.py l. 165-173) escompte et affacture tant que le manque G > 0, et emprunte à partir de la semaine 2 sur la pire semaine prévue ; le pack dit « aucun escompte proposé » (`credit_clients`), « aucune facture cédée » et « sous la moitié du découvert autorisé » (`financement`, module et actions) ; la règle `pilote_automatique` omet l'affacturage | `credit_clients` : « relance de chaque facture en retard ; escompte proposé sur une facture à plus de 3 semaines de l'échéance quand la trésorerie prévue manque ». `financement` : « crédit de trésorerie dès la semaine 2, calé sur la pire semaine prévue plus une semaine de décaissements, arrondi au millier, dans le plafond ; affacturage des factures si le manque reste ». Règle : « … escompte ou affacturage si le manque est proche … ». Textes, aucun chiffre. **Corrigé le 2026-12-07** (textes acceptés par l'orchestrateur, délégation de l'utilisateur) : ces textes posés dans le pack (modules, actions `proposer_escompte`, `emprunter`, `affacturer`, règle) | game-designer (`ai/packs/finance_entreprise.yaml`) | oui (levé) |
| D3-2 | factory_game.py l. 1511 : « Frais financiers nets cumulés » ; l'annexe 0013 § 4 bis, point 3 garde « Coût net du financement » faute de classement PCG relu (n° 26) | « Coût net du financement cumulé : … » ; test du texte | moteur-jeu | oui (levé le 08/12 ; test : D3-10) |
| D3-3 | factory_game.py l. 1526 : « à 3,83 % par an » ; D1 § 3 : « taux nominal annuel » | « au taux nominal annuel de 3,83 % » | moteur-jeu | non (levé le 08/12) |
| D3-4 | Flux du dossier soudage (5 000 € par an et par ligne) contre flux mesuré 14 757 à 22 735 € par an et par ligne (graines 5 à 8) : le débrief affiche « VAN de 93 576 € (prévue : 9 927 €) » sans explication ; la note (« 2 % de matière, 100 € par semaine ») était fausse (corrigée le 07/12) | 1) moteur-jeu : dire quel effet produit le flux (rebuts x 0,3, MTBF x 1,5, ventes perdues du rejeu de base ?), sur 1 à 3 lignes et 3 profils ; 2) puis décision de chiffre (à demander) : recaler le flux du dossier près de la médiane mesurée, ou garder un dossier prudent et ajouter au débrief la leçon « le dossier sous-estimait les pannes évitées au goulot » | moteur-jeu (mesure), game-designer (valeur, après accord) | oui (levé le 08/12 : marge corrigée de la variation de stock, flux équilibré proche du dossier, débrief nuancé, note du pack à jour ; aucun chiffre changé) |
| D3-5 | `unmet` faux dans 3 jeux finance sur 4 (F02, F03, F04) : « La comptabilité et la finance ne sont pas simulées dans cette usine. » ; factory_design.py l. 32 applique la règle de mots-clés quel que soit le pack choisi (C4 f) | ne pas appliquer cette règle quand le pack choisi est `finance_entreprise` ; relancer F02 à F04 (graine + 1000) | ia-runtime | oui (levé : corrigé, vérifié le 08/12, F01 à F04 rejoués deux fois, graines du jeu V et + 1000 : `unmet` vide 8 fois sur 8, phrase absente) |
| D3-6 | J04 refusé (C9) : D17 absent, 3,9 pannes attendues au goulot sous `BREAKDOWNS_MIN = 4` (generation.py l. 211-214) ; le passif atteint les 4 critères, `playable` faux | décision à prendre : seuil (mesure des graines 1 à 36 à refaire) ou conception plus sévère (D14, `mtbf_factor`) ; puis relance de J04 | moteur-jeu ; game-designer (valeur) ; ia-runtime (D14) | oui (levé : `BREAKDOWNS_MIN = 3`, note usine.yaml ; J04 rejoué le 08/12 : C9 passe, pilote 5/5 atteints, passif `trs` et `breakdowns_avoided` partiels) |
| D3-7 | F02 et F04 : brief centré sur la VAN ou le financement d'une ligne, module `investissement` non joué ; TRI, délai de récupération, défaillance client absents de `unmet` (C10) | concept : jouer `investissement` quand le brief cite VAN, rendement ou investissement ; déclarer les notions non simulées | ia-runtime | non (en partie corrigé : `factory_design._with_investment` ; quatrième passe, F02 et F04 jouent `investissement` 4 fois sur 4. Reste ouvert : `unmet` vide alors que TRI (F04), délai de récupération (F02), défaillance client (F04) et créances douteuses (F01) ne sont pas simulés) |
| D3-8 | Étape « monde » en repli 4 fois sur 4 pour la finance (« buildings : entre 2 et 3 ») ; titres avec anglicismes (« stockouts », « cash flow ») | prompt du monde et des titres | ia-runtime ; moteur-jeu (`complete_world`) | non (corrigé, vérifié pour le monde : repli 1 fois sur 4 aux graines du jeu V (F02), 0 sur 4 à + 1000 ; « stockouts » reste dans le titre de F02) |
| D3-9 | Outil `eval_audit_games` (C1) : nombres négatifs comparés sans signe (F02 : -37 500) ; sommes du moteur non reconnues (J08 : 143 = 142,86 min, vérifié à la main) ; faux échecs | signe et sommes dans `trace_numbers` | ia-runtime | non (corrigé, vérifié : J08 passe C1 le 08/12) |
| D3-10 | Tests des textes D3-2 et D3-3 : aucun test n'exige « Coût net du financement cumulé » ni « nominal » (test_factory_finance.py l. 372 retire « un taux nominal de » avant de comparer) | deux assertions | moteur-jeu | non (corrigé, vérifié : assertions l. 356 et 377 de `test_factory_finance.py`, 24 tests passent le 08/12 ; l. 356 n'exige que le début « Coût net du financement ») |
| D3-12 | Outil (C1) : J09 le 08/12, « Stock fini et en-cours à 223 » non retrouvé ; vérifié à la main : 125 (stock PF) + 48 + 50 (en-cours de l1 et l2), semaine 2 = 223, fait juste (factory_game.py l. 1428-1432) ; somme de deux feuilles différentes, faux échec | reconnaître `quantity + wip` dans `trace_numbers` | ia-runtime | non (corrigé : sommes de 2 à 3 feuilles ; vérifié, J09 sans échec automatique le 08/12, audit-2026-12-08-d3c) |
| D3-11 | Passif gagnant dans le pack finance. Sans modèle (`generate`, découverte, 12 sem., graines 5 à 12, aléas rares et fréquents, 15 jeux de modules) : passif gagnant 60 fois sur 240 ; `fournisseurs` seul, `investissement` seul, ou les deux : 4 graines sur 4 en découverte et en équilibre ; `credit_clients` seul : graine 8 (découverte), 5 (équilibre). Avec le modèle : F01 à graine + 1000 (`fournisseurs`, `credit_clients`) : le passif atteint les 4 critères, `playable` faux, et `run_design` ne fait que l'avertir (design_team.py l. 386-388). Un passif qui retient le rôle `fournisseurs` atteint « 0 jour sans matière » : à expliquer | 1) moteur-jeu : cause (matière initiale, pilote des modules non joués) et mesure ; 2) puis, au choix (à décider) : cibles ou valeurs du pack (game-designer), jeux de modules exigés (au moins `credit_clients` ou `financement`), ou passif gagnant = refus avec relance du concept. **Cause (08/12, grille sans modèle de 1 080 parties : 15 jeux de modules, 3 profils, graines 5 à 8, 1 à 3 lignes, aléas rares et fréquents ; passif gagnant 226 fois)** : 1) `fournisseurs` et `investissement` n'ont que des décisions facultatives et leur pilote ne fait rien : les dettes sont payées à l'échéance par la clôture (`finance.week_close`), pas par une action ; la matière est commandée par le pilote de l'usine sur le budget trésorerie + découvert, que le pilote de `financement` (module non joué) alimente : d'où 0 jour sans matière. Passif = pilote, donc il atteint des cibles calées sur le pilote. `credit_clients` seul : le pilote finance aussi ; les retards non relancés paient 2 semaines plus tard avec pénalités. 2) Avec `financement` joué, 8 passifs gagnants (graine 6, 2 lignes, découverte) : départ 3 semaines + découvert couvraient juste les coûts payés comptant d'avant le premier encaissement. **Correction** (pack, 08/12) : `required_modules: [financement]` (la leçon centrale ; les 4 plans de rôles le tiennent déjà) ; découverte `cash_weeks` 3 -> 2,5. **Code à faire** : moteur-jeu, `factory_generation.generate_factory` : `GameRuleError` « Module obligatoire du pack … : Trésorerie et financement » si un id de `pack.get("required_modules", [])` manque à `params.modules`, plus un test ; ia-runtime, `llm/factory_design.py` l. 167 : ajouter d'office les modules obligatoires au choix du modèle avant GameParams ; option : `design_team.py` l. 386-388, passif gagnant = refus et relance plutôt qu'avertissement. **Mesure simulée** (filtre des jeux sans `financement`, cash 2,5 par monkeypatch, 8 jeux de modules x 3 profils x graines 5 à 8 x 1 à 3 lignes x 2 niveaux d'aléas = 576) : passif gagnant 0 sur 568 ; découverte : pilote 4/4 critères 184 sur 184 ; équilibré : jouable 192 sur 192 (16 partiels sur les jours sans matière, graine 6, 1 ligne) ; expert : 8 non jouables (pilote), le pilote peine ; 8 erreurs de génération (D3-14). Découverte, graines 1 à 16 : passif sans matière 94 sur 94 | moteur-jeu (code) ; ia-runtime (conception) ; game-designer (pack : fait) | oui (levé le 08/12 : `GameRuleError` sans `financement` (factory_generation.py l. 27), ajout d'office (factory_design.py l. 179) ; grille de 576 parties : passif gagnant 0 ; F01 à F04 : `financement` 15 fois sur 15, passif gagnant 0, § 10) |
| D3-13 | F03 (graine du jeu V, découverte, `financement` + `fournisseurs`) : le pilote n'a que « partiel » sur le DSO, contre « atteint » exigé en découverte (C9) ; sans modèle, 0 sur 240 : la cause tient aux paramètres choisis par le modèle | moteur-jeu : refaire la spec de F03 (`run_design`, entrées F03 de ai/evals/design.variete.jsonl, qwen2.5:3b : sortie identique sur deux lancements le 08/12) et dire pourquoi le pilote manque une cible calée sur lui. **Cause (08/12)** : la cible de DSO (délai + 13 j) n'est pas calée sur le pilote. 13 = 6 j d'arrondi à la semaine + 7 j pour la dernière facture tombée en retard ; à 30 j, l'arrondi ne prend que 5 j : il reste 1 j, soit 3 % de ventes des 5 dernières semaines au-dessus de la moyenne de la partie (aléa de demande, montée en cadence). Reproduit sans modèle : découverte, graine 14, aléas fréquents, 1 à 3 lignes, DSO 36,4 j puis 43,4 j en semaine 12 (cible 43). F03 relancé le 08/12 : le modèle choisit cette fois `financement`, `fournisseurs`, `credit_clients`, 1 ligne, DSO 42,7 j (cible 43), atteint : sortie non stable. **Correction** (règle écrite dans la note `criteria.dso` du pack) ; **code à faire** : moteur-jeu, `generation._finance_targets` : `dso = max(délai + dso_margin_days, math.ceil(pilot["dso"]))` (`final_kpis` porte déjà `dso`), partiel = cible + marge du profil, plus un test (graine 14, fréquents). **Mesure simulée** (monkeypatch, découverte, graines 5 à 8 et 14, 10 à 12 semaines, `financement` seul et les 4 modules) : pilote 4/4 sur 174 ; cible portée à 44 j dans les 6 cas de la graine 14 ; passif gagnant 0 | moteur-jeu | oui (levé le 08/12 : generation.py l. 191 ; grille, découverte : pilote 4/4 critères 192 fois sur 192 ; F03 rejoué deux fois, DSO atteint 4 fois sur 4) |
| D3-14 | Erreur du moteur à la génération : `KeyError: 'of66'` dans `factory.py` l. 1074 (`_qc`, `self.ofd[self.lot_of[code >> 1]]`) : un lot en contrôle qualité dont l'ordre de fabrication n'est plus dans `fs["ofs"]` (gardé par `lot_of`, KEPT_LOTS). Reproduit : finance, découverte, `financement`, graine 5, 3 lignes, aléas rares, 10 à 12 semaines, découverte à 2,5 semaines (8 jeux de modules sur 8) ; avec le pack d'avant : graine 4, 3 lignes ; aussi graines 3 et 15. La génération échoue : partie impossible | cause et correction dans `factory.Sim` (garder l'OF tant qu'un de ses lots circule, ou ignorer un lot orphelin), test de non-régression sur ces graines ; pack usine à vérifier aussi | moteur-jeu | oui (levé le 08/12 : la purge de `dump` (factory.py) garde l'OF dont un lot est au contrôle qualité ; grille de 576 parties, 1 à 3 lignes : 0 erreur de génération) |
| D3-15 | Repli du parcours invalide quand le module `investissement` est joué : notion `van` sans indicateur (`indicators: []`), `default_objectives` ne peut la relier à aucun indicateur | `indicators: [net_cash]` (le capex sort de la trésorerie nette, factory_game `_h_invest`) | game-designer (pack) | oui (levé le 08/12 : grille, repli du parcours invalide 0 sur 576) |
| D3-16 | Contrôle `design.fact_check` : parcours de l'IA replié 15 fois sur 15 (F01 à F04, quatrième passe : 8 parties sur l'état final, 7 juste avant D3-15). Repli juste : 12 textes faux ou dégradés (« délais […] varient selon le type de fournisseur », « urs urs urs », « taux de rendement de différents types de financement », OTIF et découvert, phrases coupées) ; 3 faux positifs sur le fond (« Comprendre les délais de paiement légaux et comment ils affectent la trésorerie », F03 graine 23 ; « investissements avec la VAN la plus élevée », F02 graine 22 ; F03 graine 1023), chacun avec un autre défaut (verbe non observable, phrase coupée, sans verbe). Aucune phrase fausse livrée : le repli est le parcours sourcé du pack | ia-runtime : parcours de l'IA trop rarement fidèle avec qwen2.5:3b (longueur, troncature) ; mesurer le taux de repli sur `design.fact_check.jsonl` | ia-runtime | non |

Corrigés par game-designer le 2026-12-08 (pack finance) : citations des règles `ventes_a_credit`, `penalites`,
`taux_nominal` au format « Fiche <nom> : … » (C2 ; 0 fautive sur les 4 specs régénérées) ; tutoriel `indicateurs`
(« le DPO et les agios face à leur cible » : ils n'en ont pas) ; notes des flux des dossiers (D3-4).

## 7. Après la signature
1. Fait le 08/12 (§ 10) : code de D3-11, D3-13, D3-14 ; F01 à F04 relancés ; grille sans modèle sur le code réel.
2. Fait le 08/12 (§ 10) : calibrage finance, graines 5 à 8, pilote contre passif (annexe § 10, D3.2).
3. Échéance : taux de pénalités et plancher valables jusqu'au 31/12/2026 ; à relire au 1er janvier 2027.
4. Remarque de conception (non bloquante) : dans les 4 jeux finance, le passif atteint trésorerie nette, DSO et coût du
   financement (aucune vente, aucun achat) ; il n'échoue que par le manque de matière.

## 8. Jeux conçus par l'équipe d'agents (2026-12-07, qwen2.5:3b)
- Finance, série V3 (F01 à F04, `run_design`, mêmes entrées que `eval_design_variety`) :
  ai/evals/results/jeux-ia-finance-2026-12-07/. F01 conforme après correction du pack ; F02, F03, F04 refusés (D3-5).
  Fiches : jeux-ia/F01-d3.md à F04-d3.md.
- Usine, protocole J01 à J10 (`eval_audit_games`) : ai/evals/results/audit-2026-12-07-d3/ (resume-1.md, resume-2.md).
  8 sans échec automatique ; J08 : C1, faux échec (D3-9) ; J04 : C9, refusé (D3-6, fiche jeux-ia/J04-d3.md). Textes des
  J lus seulement sur J04 et J08.

## 9. Seconde passe (2026-12-08, qwen2.5:3b)
- Finance : `eval_design_variety --only F01,F02,F03,F04 --label d3b` (ai/evals/results/design-variete-2026-12-08/d3b.md),
  puis `run_design` avec pilote et passif sur les graines du jeu V et + 1000. `unmet` vide 8 fois sur 8 (D3-5 levé) ;
  repli du monde 1 sur 4 (F02), puis 0 sur 4. C9 : F01, F02, F04 passent aux graines du jeu V ; F03 échoue (D3-13) ;
  à + 1000, F01 a un passif gagnant (D3-11).
- Usine : `eval_audit_games`, J01 à J10 (ai/evals/results/audit-2026-12-08-d3b/resume.md). 9 sans échec automatique ;
  J04 passe C9 et J08 passe C1. J09 : C1, faux échec (D3-12, 223 vérifié à la main).

## 10. Quatrième passe (2026-12-08, code corrigé non commité, qwen2.5:3b)
- Finance avec le modèle (`run_design`, entrées F01 à F04 de `design.variete.jsonl`, graines du jeu V et + 1000,
  pilote et passif rejoués ; sorties brutes dans le scratchpad de la session, non versionnées) : `financement` 8 fois
  sur 8 ; `investissement` pour F02 et F04 (4 sur 4), pas pour F01 et F03 (brief sans VAN ni rendement) ; `unmet`
  vide (D3-7) ; passif gagnant 0 sur 8 (`stockouts` non atteint partout) ; pilote 4/4 critères dans les 4 parties en
  découverte, expert : F02 graine 1022 et F04 (2 graines) partiels sur `stockouts` (le pilote peine, attendu) ;
  monde en repli 1 fois sur 8 (F02 graine 22, « buildings ») ; parcours en repli 8 fois sur 8 (D3-16).
- Sans modèle (`generate`, 8 jeux de modules avec `financement`, 3 profils, graines 5 à 8, 1 à 3 lignes, aléas rares
  et fréquents, 12 semaines, 576 parties) : 0 erreur de génération ; passif gagnant 0 ; pilote 4/4 critères :
  découverte 192 sur 192, équilibré 176 sur 192, expert 72 sur 192 ; repli du parcours invalide 0 ; partie sans
  `financement` refusée (`GameRuleError : Modules obligatoires pour ce pack : financement.`).
- Usine : `eval_audit_games`, J01 à J10 (ai/evals/results/audit-2026-12-08-d3c/resume.md) : 0 échec automatique,
  OTIF du pilote 100 % partout ; J09 passe C1 (D3-12).

## Signature
Signée par délégation de l'utilisateur, le 2026-12-08, sur vérification de game-designer (audit D3 : 49 points
conformes, 0 bloquant ; D3-7 et D3-16 ouverts, non bloquants). `ai/domains.yaml` : `finance-entreprise: audit: signe`
(annexe § 10, D3.4). À refaire si le pack change de sha256 ou au 1er janvier 2027 (taux des pénalités, § 7, point 3).

Relu par game-designer le 2026-12-07 (partie sans modèle).
