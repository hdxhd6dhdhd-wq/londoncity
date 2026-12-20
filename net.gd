extends Node
# Autoload باسم Net. نفس الملف يشتغل باللعبة وبالسيرفر (لا تغيّر غير SERVER_URL).

signal joined(saved: Dictionary)
signal join_failed(reason: String)
signal state_received(id: int, player_name: String, pos: Vector3, rot_y: float, speed: float, on_floor: bool)
signal player_left(id: int)
signal disconnected

const SERVER_URL := "wss://YOUR-APP.onrender.com"  # <-- غيّره برابط Render. للتجربة المحلية: ws://127.0.0.1:8080
const MAX_PLAYERS := 20

var is_server := false
var online := false
var my_name := ""
var my_pin := ""

# السيرفر فقط
var names := {}   # id -> اسم اللاعب
var stored := {}  # id -> بيانات اللاعب المحفوظة

func _ready() -> void:
	if DisplayServer.get_name() == "headless" or "--server" in OS.get_cmdline_user_args():
		is_server = true
		_start_server()

# ======================= السيرفر =======================
func _start_server() -> void:
	var port := 8080
	if OS.has_environment("PORT"):
		port = int(OS.get_environment("PORT"))
	var peer := WebSocketMultiplayerPeer.new()
	var err := peer.create_server(port)
	if err != OK:
		push_error("Cannot start server, error %d" % err)
		return
	multiplayer.multiplayer_peer = peer
	multiplayer.peer_disconnected.connect(_server_peer_left)
	print("Server running on port ", port)

func _server_peer_left(id: int) -> void:
	if names.has(id):
		print("left: ", names[id])
		names.erase(id)
		stored.erase(id)
		_player_left.rpc(id)

@rpc("any_peer", "reliable")
func _register(player_name: String, pin: String) -> void:
	if not is_server:
		return
	var id := multiplayer.get_remote_sender_id()
	player_name = player_name.strip_edges().left(16)
	if player_name.length() < 2 or pin.length() < 4:
		_reject.rpc_id(id, "الاسم أو الرمز السري قصير")
		return
	if names.size() >= MAX_PLAYERS:
		_reject.rpc_id(id, "السيرفر ممتلئ (20 لاعب)")
		return
	if player_name in names.values():
		_reject.rpc_id(id, "هذا الاسم داخل اللعبة الحين")
		return
	names[id] = player_name  # حجز الاسم قبل ما نحمّل البيانات
	var hashed := pin.sha256_text()
	var data: Dictionary = await _db_load(player_name)
	if not names.has(id):
		return  # قطع الاتصال أثناء التحميل
	if data.has("_pin") and data["_pin"] != hashed:
		names.erase(id)
		_reject.rpc_id(id, "الرمز السري غلط")
		return
	if not data.has("_pin"):
		data["_pin"] = hashed
		_db_save(player_name, data)
	stored[id] = data
	var out := data.duplicate()
	out.erase("_pin")
	print("joined: ", player_name, " (", names.size(), "/", MAX_PLAYERS, ")")
	_accepted.rpc_id(id, out)

@rpc("any_peer", "unreliable")
func send_state(pos: Vector3, rot_y: float, speed: float, on_floor: bool) -> void:
	if not is_server:
		return
	var id := multiplayer.get_remote_sender_id()
	if names.has(id) and stored.has(id):
		_recv_state.rpc(id, names[id], pos, rot_y, speed, on_floor)

@rpc("any_peer", "reliable")
func save_progress(data: Dictionary) -> void:
	if not is_server:
		return
	var id := multiplayer.get_remote_sender_id()
	if not stored.has(id):
		return
	for k in data.keys():
		if str(k) != "_pin" and stored[id].size() < 30:
			stored[id][k] = data[k]
	_db_save(names[id], stored[id])

# ======================= قاعدة البيانات (Supabase) =======================
func _db_headers(extra: Array = []) -> PackedStringArray:
	var key := OS.get_environment("SUPABASE_KEY")
	var h := ["apikey: " + key, "Authorization: Bearer " + key, "Content-Type: application/json"]
	h.append_array(extra)
	return PackedStringArray(h)

func _db_save(player_name: String, data: Dictionary) -> void:
	var url := OS.get_environment("SUPABASE_URL")
	if url == "":
		return  # تجربة محلية بدون قاعدة بيانات
	var req := HTTPRequest.new()
	add_child(req)
	var body := JSON.stringify({"username": player_name, "data": data})
	req.request(url + "/rest/v1/players", _db_headers(["Prefer: resolution=merge-duplicates"]), HTTPClient.METHOD_POST, body)
	await req.request_completed
	req.queue_free()

func _db_load(player_name: String) -> Dictionary:
	var url := OS.get_environment("SUPABASE_URL")
	if url == "":
		return {}
	var req := HTTPRequest.new()
	add_child(req)
	req.request(url + "/rest/v1/players?select=data&username=eq." + player_name.uri_encode(), _db_headers(), HTTPClient.METHOD_GET)
	var res = await req.request_completed
	req.queue_free()
	if res[1] == 200:
		var arr = JSON.parse_string(res[3].get_string_from_utf8())
		if arr is Array and arr.size() > 0 and arr[0]["data"] is Dictionary:
			return arr[0]["data"]
	return {}

# ======================= اللاعب =======================
func connect_to_server(player_name: String, pin: String) -> void:
	my_name = player_name.strip_edges()
	my_pin = pin
	var peer := WebSocketMultiplayerPeer.new()
	var err := peer.create_client(SERVER_URL)
	if err != OK:
		join_failed.emit("رابط السيرفر غلط (SERVER_URL)")
		return
	multiplayer.multiplayer_peer = peer
	if not multiplayer.connected_to_server.is_connected(_on_connected):
		multiplayer.connected_to_server.connect(_on_connected)
		multiplayer.connection_failed.connect(_on_conn_failed)
		multiplayer.server_disconnected.connect(_on_server_lost)

func _on_connected() -> void:
	_register.rpc_id(1, my_name, my_pin)

func _on_conn_failed() -> void:
	multiplayer.multiplayer_peer = null
	join_failed.emit("ما كدرت أتصل بالسيرفر. جرّب مرة ثانية")

func _on_server_lost() -> void:
	online = false
	multiplayer.multiplayer_peer = null
	disconnected.emit()

@rpc("authority", "reliable")
func _accepted(data: Dictionary) -> void:
	online = true
	joined.emit(data)

@rpc("authority", "reliable")
func _reject(reason: String) -> void:
	(func(): multiplayer.multiplayer_peer = null).call_deferred()
	join_failed.emit(reason)

@rpc("authority", "unreliable")
func _recv_state(id: int, player_name: String, pos: Vector3, rot_y: float, speed: float, on_floor: bool) -> void:
	if id != multiplayer.get_unique_id():
		state_received.emit(id, player_name, pos, rot_y, speed, on_floor)

@rpc("authority", "reliable")
func _player_left(id: int) -> void:
	player_left.emit(id)
