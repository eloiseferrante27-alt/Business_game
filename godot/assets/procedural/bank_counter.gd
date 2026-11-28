@tool
extends GmixAsset
## Comptoir d'accueil d'agence bancaire : meuble bois à plan clair (hauteur 1,1 m), vitre de séparation avec
## deux guichets, écran et tampon côté employé. Le client se tient côté +Z (façade du meuble).
## Emprise : 3,0 (X) x 1,0 (Z) x 1,65 m. Un seul maillage fusionné ; collision : un bloc.


func _ready() -> void:
	super()
	_rebuild()


func _rebuild() -> void:
	if not is_node_ready():
		return
	Mesher.clear(self)
	var batch := Mesher.Batch.new()
	batch.box(Vector3(3.0, 1.06, 0.9), Vector3(0, 0.53, 0.05), Palette.WOOD_DARK)  # corps du meuble
	batch.box(Vector3(3.0, 0.04, 1.0), Vector3(0, 1.08, 0), Palette.WALL_LIGHT)  # plan de comptoir
	batch.box(Vector3(2.9, 0.1, 0.02), Vector3(0, 0.1, 0.5), Palette.DARK)  # plinthe
	batch.box(Vector3(1.0, 0.5, 0.02), Vector3(0, 0.6, 0.5), Palette.TURQUOISE)  # bandeau de façade
	for x in [-1.0, 1.0]:  # vitre de séparation avec fente de guichet
		batch.box(Vector3(0.8, 0.5, 0.02), Vector3(x, 1.38, 0.1), Palette.GLASS)
		batch.box(Vector3(0.8, 0.02, 0.04), Vector3(x, 1.12, 0.1), Palette.STEEL)
		batch.box(Vector3(0.8, 0.03, 0.04), Vector3(x, 1.64, 0.1), Palette.STEEL)
	batch.box(Vector3(0.4, 0.3, 0.04), Vector3(-0.9, 1.25, -0.2), Palette.DARK)  # écran employé
	batch.box(Vector3(0.36, 0.24, 0.01), Vector3(-0.9, 1.25, -0.175), Palette.SCREEN)
	batch.box(Vector3(0.12, 0.1, 0.06), Vector3(-0.9, 1.15, -0.2), Palette.DARK)  # pied
	batch.box(Vector3(0.18, 0.02, 0.12), Vector3(0.9, 1.11, -0.1), Palette.RUST)  # tampon
	batch.build(self)
	Mesher.collider(self, [[Vector3(3.0, 1.1, 1.0), Vector3(0, 0.55, 0)]])
