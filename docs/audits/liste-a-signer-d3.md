# Audit D3 : finance d'entreprise et valeurs de T4, T5, T7 (exigence n° 1)
Audit d'exactitude final du second domaine (ADR 0013, l. 284 ; annexe 0013 § 10, « D3 »). Partie sans modèle, relue
par game-designer le 2026-12-07. Pack `finance_entreprise` (sha256 778fe6251fbebd8cac26cb074f40a0dca46172b35fa2f2fec3dcdb2bebdd4db8,
copie de travail après les notes de provenance du 07/12), pack `usine` (sha256 49a22a0d24aa15bd6b79ffd430ea7d863338c041e8cc0d8e489c36b40c92216e),
code du commit a68fe37 (07/12/2026) plus copie de travail. Conventions de calcul : `finance-entreprise-conventions.md`
(D1). Protocole des jeux conçus par l'IA : `protocole-jeux-ia.md` (version 1).

**État au 2026-12-07 : non signée.** 49 points relus : 45 conformes, 4 à corriger (D3-1 à D3-4). Il reste aussi l'étape
des jeux conçus par l'équipe d'agents (§ 7). `ai/domains.yaml` garde `finance-entreprise: audit: a_signer`.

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
| 20 | Flux du dossier soudage 5 000 € par an et par ligne | tableau, débrief | calibre | **mesure du 07/12 : 3 à 4,5 fois plus** (§ 4) | à corriger (D3-4) |
| 21 | Flux du dossier découpe 4 000 € par an et par ligne | tableau, débrief | calibre | piège du goulot ; mesuré 2 865 à 7 160 € pour 2 lignes ; note corrigée le 07/12 (« bien plus faible », pas « nul ») | conforme |
| 22 | Durée de partie 10 à 12 semaines | partie | calibre | premier encaissement en semaine 6, 8 ou 10 | conforme |
| 23 | Trésorerie initiale 3 / 3 / 2,5 semaines | partie | calibre | jouabilité (passif en échec) | conforme |
| 24 | Cibles : trésorerie nette (0,6), DSO + 13 j, coût du pilote, 0 jour sans matière | règle `objectifs` | calibre | calées sur le pilote, mesure du 30/11 (12/12, 11/12, 5/12 ; passif 0/12) | conforme |
| 25 | Jours calendaires 365, hors taxe, taux / 52 | règles, libellés « DSO (jours calendaires) » | source | D1 : L441-10 ; R314-2 (Code de la consommation) ; directive 2011/7/UE | conforme |
| 26 | Libellé « Coût net du financement » | bandeau, objectifs | décision D3 | **gardé** : le passage à « frais financiers » demandait de relire le classement PCG de la commission d'affacturage et des pénalités ; la fiche PCG du corpus ne couvre que 661, 665, 765 (PDF ANC 2026 non lisible ici). « Frais financiers » refusé tant que ce n'est pas relu | conforme |
| 27 | 12 notions finance (textes) | aide, débrief | source | chacune avec sa fiche ; `delais_de_paiement` et `penalites_de_retard` relues mot pour mot face à L441-10 le 2026-12-07 ; `credit_court_terme` « moins cher que le découvert » : vrai aux dates lues (3,68 / 3,90 % contre 4,64 / 5,07 %, avril et juillet 2026) | conforme |
| 28 | Alertes `overdraft_near` (80 %), `payables_held`, `receivable_late`, `payables_due` | alertes | calibre / source | 80 % indicatif ; L441-10 ; ROME M1203 | conforme |
| 29 | Aléas : acier + 10 %, demande ± 15 %, + 30 points de retard | annonces | calibre | `pilotage.effets_aleas` de l'usine : ampleurs indicatives, non sourcées | conforme |
| 30 | Direction financière dans le hall, banque à 5 km | monde | calibre / source | U3 = A (28/11) ; ROME M1205 ; agence locale indicative | conforme |
| 31 | Rôles finance (7 intitulés) | rôles | source | ROME v62 (19/10/2026), open data lue le 2026-11-28 ; découpage des actions `calibre` | conforme |
| 32 | VAN des dossiers (9 927,10 € et 7 941,68 € à 2 lignes) | tableau, Julien, débrief | source | recalculée à la main (§ 4), écart 0,00 € | conforme |
| 33 | « Sans joueur : » des modules `credit_clients` et `financement`, règle `pilote_automatique` | aide, carte des rôles (game_text.gd l. 560) | - | **faux face au code** (D3-1) | corrigé le 2026-12-07 (D3-1) |
| 34 | Julien : « Frais financiers nets cumulés » | dialogue (fait du moteur) | - | contredit le n° 26 et l'annexe 0013 § 4 bis, point 3 (D3-2) | à corriger (D3-2) |
| 35 | Banquier : « à 3,83 % par an » | dialogue (fait du moteur) | - | sans « nominal » : contredit D1 § 3 et le commentaire du département `banque` (D3-3) | à corriger (D3-3) |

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
| D3-2 | factory_game.py l. 1511 : « Frais financiers nets cumulés » ; l'annexe 0013 § 4 bis, point 3 garde « Coût net du financement » faute de classement PCG relu (n° 26) | « Coût net du financement cumulé : … » ; test du texte | moteur-jeu | oui |
| D3-3 | factory_game.py l. 1526 : « à 3,83 % par an » ; D1 § 3 : « taux nominal annuel » | « au taux nominal annuel de 3,83 % » | moteur-jeu | non, correction exigée |
| D3-4 | Flux du dossier soudage (5 000 € par an et par ligne) contre flux mesuré 14 757 à 22 735 € par an et par ligne (graines 5 à 8) : le débrief affiche « VAN de 93 576 € (prévue : 9 927 €) » sans explication ; la note (« 2 % de matière, 100 € par semaine ») était fausse (corrigée le 07/12) | 1) moteur-jeu : dire quel effet produit le flux (rebuts x 0,3, MTBF x 1,5, ventes perdues du rejeu de base ?), sur 1 à 3 lignes et 3 profils ; 2) puis décision de chiffre (à demander) : recaler le flux du dossier près de la médiane mesurée, ou garder un dossier prudent et ajouter au débrief la leçon « le dossier sous-estimait les pannes évitées au goulot » | moteur-jeu (mesure), game-designer (valeur, après accord) | oui |

## 7. Reste avant la signature
1. D3-1 à D3-4 corrigés et revérifiés (tests de pack, `test.ps1 -Fast`, nouveau débrief à la main).
2. Jeux conçus par l'équipe d'agents (après la passe qa) : protocole `protocole-jeux-ia.md` sur les 4 jeux finance de la
   série V et les 10 jeux rejoués (`ai/evals/results/audit-<date>-t9/`, dont les 7 « respect de la demande à
   améliorer ») ; fiches `jeux-ia/*-d3.md` ; `eval_audit_games` sans échec ; D17 mesuré sur J04.
3. Mesures de moteur-jeu (annexe § 10, D3.2) : calibrage finance, graines 5 à 8, pilote contre passif.
4. Échéance : taux de pénalités et plancher valables jusqu'au 31/12/2026 ; à relire au 1er janvier 2027.

## Signature
Non signée. Forme prévue, seulement si aucun point ne reste « à corriger » : « signée par délégation de l'utilisateur,
le <date>, après vérification de <qui> ». Puis `ai/domains.yaml` : `finance-entreprise: audit: signe` (annexe § 10, D3.4).

Relu par game-designer le 2026-12-07 (partie sans modèle).
