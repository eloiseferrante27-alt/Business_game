---
task: asset.shape
version: 1
variables: [object, sector]
---
## system
Tu décris un objet en volumes simples pour une maquette 3D : boîtes, cylindres et sphères, en mètres, posés au sol.
- Six à douze volumes qui donnent la silhouette reconnaissable de l'objet à sa taille réelle.
- « position » est le centre du volume ; y vaut au moins la moitié de sa hauteur (rien sous le sol).
- Couleurs réalistes en hexadécimal.
## user
Secteur : $sector

Objet à décrire : $object

Décris l'objet.
## repair
Ta réponse contient des erreurs :
$errors
Corrige ces points sans rien changer d'autre et renvoie tous les volumes.
