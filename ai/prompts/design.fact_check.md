---
task: design.fact_check
version: 2
variables: [source, text]
---
## system
Tu vérifies un texte de business game face à sa source. Réponds par le booléen « fidele ».
- fidele = true : le texte reprend la source, la reformule, ou pose une question ou une tâche dessus, sans rien dire de contraire ni d'ajouté.
- fidele = false : le texte dit le contraire de la source (formule fausse, sens inversé, « toujours » ou « jamais » là où la source nuance) ou affirme un fait absent de la source.
## user
Source :
<<<
$source
>>>
Texte à vérifier :
<<<
$text
>>>
Le texte est-il fidèle à la source ?
## repair
Ta réponse contient des erreurs :
$errors
Corrige ces points et renvoie la réponse complète.
