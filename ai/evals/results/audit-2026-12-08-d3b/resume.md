# Audit des jeux IA - 2026-12-08

Modèle : qwen2.5:3b

| Id | Secteur | Niveau | Sem. | Modules | Repli | Essais | unmet | Échecs auto | OTIF pilote | ms | Tokens | Échecs avant (19/11) | Niveau / ton demandés | Niveau / ton obtenus |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| J01 | industrie | decouverte | 4 | pilotage,production,maintenance | non | 1 | - | - | 100.0 | 2593 | 1529 | ? | libre / libre | decouverte / mixte |
| J02 | automobile | expert | 12 | pilotage,production,maintenance | non | 1 | - | - | 100.0 | 2904 | 1525 | ? | expert / libre | expert / exigeant |
| J03 | industrie | equilibre | 12 | pilotage,production,maintenance | non | 1 | - | - | 100.0 | 3264 | 1543 | ? | libre / libre | equilibre / mixte |
| J04 | industrie | decouverte | 12 | production,maintenance | non | 1 | - | - | 100.0 | 2921 | 1521 | C9 | libre / libre | decouverte / mixte |
| J05 | automobile | decouverte | 12 | pilotage | non | 1 | - | - | 100.0 | 3140 | 1520 | - | decouverte / libre | decouverte / mixte |
| J06 | industrie | expert | 12 | pilotage,production,maintenance | non | 1 | - | - | 100.0 | 3040 | 1510 | - | libre / exigeant | expert / exigeant |
| J07 | industrie | equilibre | 12 | pilotage,production,maintenance | non | 1 | - | - | 100.0 | 1553 | 3233 | ? | libre / libre | equilibre / exigeant |
| J08 | automobile | expert | 12 | pilotage,production,maintenance | non | 1 | - | - | 100.0 | 1782 | 1625 | ? | libre / libre | expert / exigeant |
| J09 | industrie | expert | 5 | pilotage,production,maintenance | non | 1 | Le marketing n'est pas simulé dans cette usine. | C1 | 100.0 | 3017 | 1513 | - | expert / libre | expert / exigeant |
| J10 | industrie | expert | 12 | pilotage,production,maintenance | non | 1 | Les cibles chiffrées de la demande sont fixées par le pack, pas par la demande. | - | 100.0 | 3088 | 1534 | - | libre / libre | expert / mixte |

Latence (ms) : médiane 2969, max 3264 ; tokens : médiane 1527, max 3233
