extends Node
## Contrats de l'interface sans serveur ni modèle : sélection unique et payload IA,
## désactivation et absence de requête lorsque le brouillon est déjà occupé.

var _failures: Array[String] = []
var _requests := 0

func _ready() -> void:
	var ai := GmixAISettings.new()
	var provider := Ui.select(["Ollama", "API"])
	ai.set("_provider", provider)
	ai.add_child(provider)
	for key: String in ["_ollama_url", "_api_url", "_ollama_key", "_api_key", "_ollama_model", "_api_model"]:
		var row := HBoxContainer.new()
		var field := LineEdit.new()
		row.add_child(field)
		ai.add_child(row)
		ai.set(key, field)
	for key: String in ["_clear_ollama", "_clear_api"]:
		var check := CheckBox.new()
		ai.add_child(check)
		ai.set(key, check)
	var ollama := OptionButton.new()
	var remote := OptionButton.new()
	ai.add_child(ollama)
	ai.add_child(remote)
	ai.set("_ollama_models", ollama)
	ai.set("_api_models", remote)
	var edit := ai.get("_api_model") as LineEdit
	ai.call("_set_models", remote, ["alpha", "beta"], "beta")
	_expect(not edit.get_parent().visible, "Modèle catalogue : saisie libre masquée")
	_expect(edit.text == "beta", "La sélection catalogue synchronise le modèle")
	_expect(ai.call("_payload")["api_model"] == "beta", "Payload du modèle catalogue")
	remote.selected = remote.item_count - 1
	ai.call("_choose_model", remote, edit, remote.selected)
	_expect(edit.get_parent().visible, "Nom personnalisé : saisie libre visible")
	edit.text = "private-model"
	_expect(ai.call("_payload")["api_model"] == "private-model", "Payload du modèle personnalisé")
	ai.call("_set_models", remote, ["alpha", "beta"], edit.text)
	_expect(not edit.get_parent().visible and edit.text == "private-model", "Actualiser conserve le modèle actuel")
	ai.call("_set_models", ollama, ["local-model"], "")
	var local_edit := ai.get("_ollama_model") as LineEdit
	_expect(not local_edit.get_parent().visible, "Ollama automatique : saisie libre masquée")
	_expect(ai.call("_payload")["ollama_model"] == "", "Payload vide pour la sélection automatique")
	ollama.selected = 1
	ai.call("_choose_model", ollama, local_edit, 1)
	_expect(ai.call("_payload")["ollama_model"] == "local-model", "Payload du modèle local nommé")
	ai.free()

	var draft := GmixDraftScreen.new()
	var publish := Button.new()
	draft.add_child(publish)
	draft.set("_publish", publish)
	draft.set("_game", {"status": "draft"})
	var regenerate := Button.new()
	regenerate.name = "Regenerate_entreprise"
	draft.add_child(regenerate)
	var note := LineEdit.new()
	note.name = "Note_entreprise"
	draft.add_child(note)
	draft.call("_set_busy", true)
	_expect(publish.disabled and regenerate.disabled and not note.editable, "Actions et consigne désactivées pendant une requête")
	# Compter les requêtes observables, pas seulement l'état du bouton.
	# Si une garde régresse, toute tentative vise un port local fermé, jamais le serveur configuré.
	var original_url := AppConfig.api_base_url
	AppConfig.api_base_url = "http://127.0.0.1:1"
	Api.child_entered_tree.connect(_api_child_entered)
	draft.call("_regenerate", "entreprise", "")
	draft.call("_publish_game")
	_expect(_requests == 0, "Aucun double envoi de régénération ou publication")
	Api.child_entered_tree.disconnect(_api_child_entered)
	AppConfig.api_base_url = original_url
	_expect(bool(draft.get("_busy")), "Les gardes conservent la requête active")
	draft.call("_set_busy", false)
	_expect(not publish.disabled and not regenerate.disabled and note.editable, "Actions du brouillon rétablies en fin de requête")
	draft.set("_game", {"status": "ready"})
	draft.call("_set_busy", false)
	_expect(publish.disabled, "Un jeu déjà publié ne se republie pas")
	draft.free()
	print("UI STATES %s : %d défaut(s)" % ["OK" if _failures.is_empty() else "KO", _failures.size()])
	for failure: String in _failures:
		printerr("UI STATES : " + failure)
	get_tree().quit(0 if _failures.is_empty() else 1)


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _api_child_entered(child: Node) -> void:
	if child is HTTPRequest:
		_requests += 1
