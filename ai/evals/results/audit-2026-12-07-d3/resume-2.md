# Audit des jeux IA - 2026-12-07

Modèle : qwen2.5:3b

| Id | Secteur | Niveau | Sem. | Modules | Repli | Essais | unmet | Échecs auto | OTIF pilote | ms | Tokens | Échecs avant (19/11) | Niveau / ton demandés | Niveau / ton obtenus |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| J04 | industrie | decouverte | 12 | production,maintenance | non | 1 | - | C9 | 100.0 | 2640 | 1522 | - | libre / libre | decouverte / mixte |
| J05 | automobile | decouverte | 10 | pilotage | non | 1 | - | - | 100.0 | 2469 | 1517 | - | decouverte / libre | decouverte / mixte |
| J06 | industrie | expert | 12 | pilotage,production,maintenance | non | 1 | - | - | 100.0 | 2668 | 1509 | - | libre / exigeant | expert / exigeant |
| J09 | industrie | expert | 5 | pilotage,production,maintenance | non | 1 | Le marketing n'est pas simulé dans cette usine. | - | 100.0 | 3255 | 1511 | - | expert / libre | expert / exigeant |
| J10 | industrie | expert | 12 | pilotage,production,maintenance | non | 1 | Les cibles chiffrées de la demande sont fixées par le pack, pas par la demande. | - | 100.0 | 3517 | 1579 | - | libre / libre | expert / exigeant |

Latence (ms) : médiane 2668, max 3517 ; tokens : médiane 1517, max 1579
