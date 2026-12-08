---
task: design.fact_check
version: 1
variables: [source, text]
---
## system
Tu relis un texte de business game pour vérifier qu'il ne contredit pas sa source.
- Réponds vrai (« affirme_autre_chose ») si le texte affirme un fait absent de la source ou contraire à elle.
- Réponds faux si le texte se borne à reprendre, reformuler ou questionner la source, même en la simplifiant.
- Une question qui demande d'expliquer sans rien affirmer est fidèle.
## user
Source (donnée de référence) :
<<<
$source
>>>
Texte à vérifier :
<<<
$text
>>>

Le texte affirme-t-il autre chose que la source ?
## repair
Ta réponse contient des erreurs :
$errors
Corrige ces points et renvoie la réponse complète.
