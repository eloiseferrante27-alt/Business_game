class_name GmixDemoSync
extends Node
## Mode démo : correspondance horloge murale (unix) <-> temps de la vidéo Movie Maker de ce client, écrite toutes les ~2 s
## dans <dossier>/sync_<client>.json. Avec --fixed-fps le temps de jeu suit les images, pas l'horloge murale.
## Format : {"client", "fps", "samples": [{"unix": s, "video_s": s}, ...]} (video_s = images dessinées / fps).

const PERIOD_S := 2.0
const FPS := 30  # = --fixed-fps du lanceur (run_demo.ps1)
var _client: String
var _path: String
var _samples: Array = []
var _last := -PERIOD_S


func _init(client: String, out_dir: String) -> void:
	_client = client
	_path = out_dir.path_join("sync_%s.json" % client) if not out_dir.is_empty() else ""


## Temps de la vidéo du client en secondes (images dessinées / FPS : une image enregistrée par image dessinée, en .avi ; .ogv écarte les images identiques) ; hors Movie Maker : horloge murale du processus.
static func video_s() -> float:
	return float(Engine.get_frames_drawn()) / FPS if OS.has_feature("movie") else Time.get_ticks_msec() / 1000.0


func _process(_delta: float) -> void:
	if _path.is_empty() or video_s() - _last < PERIOD_S:
		return
	_last = video_s()
	if _client.begins_with("local_") and FileAccess.file_exists(_path.get_base_dir().path_join("stop")):
		get_tree().quit()  # arrêt propre : le fichier .avi est finalisé (un kill le laisse sans index)
	_samples.append({"unix": snappedf(Time.get_unix_time_from_system(), 0.001), "video_s": snappedf(video_s(), 0.001)})
	var file := FileAccess.open(_path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({"client": _client, "fps": FPS, "samples": _samples}))
