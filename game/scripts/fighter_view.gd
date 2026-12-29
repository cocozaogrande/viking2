class_name FighterView
extends Node3D
## Draws one fighter. The pose is computed every frame from the simulation state: attacks follow the
## same blade path that is used for hits, and feet stay planted between steps.
##
## Model space: +Z forward, +X to the fighter's left, origin between the feet.

const WEAPON_TIP := {"sword": 0.84, "dane_axe": 1.1, "spear": 1.15}
const WEAPON := {"kari": "spear", "eirik": "sword", "torvald": "dane_axe"}

var fighter_id := "eirik"
var weapon_name := "sword"
var skeleton: Skeleton3D
var weapon: Node3D
var shield: Node3D
var javelin: Node3D  # in hand only while throwing
var weapon_tip := Vector3.ZERO
var weapon_base := Vector3.ZERO
var head_position := Vector3.ZERO
var chest_position := Vector3.ZERO
var trail_heat := 0.0

var _duel: SkjaldDuel
var _bones: Dictionary[String, int] = {}
var _rest: Dictionary[String, Vector3] = {}
var _parents: Dictionary[String, int] = {}
var _global: Dictionary[String, Transform3D] = {}
var _grip := {}
var _tip_length := 0.84
var _limbs := {}

var _pose: Pose
var _shown: Pose
var _time := 0.0
var _last_state := ""
var _last_swing := -1
var _blend := 0.0
var _phase := 0.0
var _planted := 1.0
var _feet: Array[Foot] = [Foot.new(), Foot.new()]
var _flinch := Vector3.ZERO
var _flinch_speed := Vector3.ZERO
var _recoil := 0.0
var _down := 0.0
var _down_spin := 0.0
var _shield_gone := false
var _dropped := false
var _breath_rate := 1.0
var _victory := 0.0


class Foot:
	var at := Vector3.ZERO
	var from := Vector3.ZERO
	var to := Vector3.ZERO
	var t := 1.0
	var span := 0.2
	var yaw := 0.0
	var ready := false
	var lifted := 0.0


class Pose:
	var hips := Vector3(0, -0.07, 0)
	var hips_rot := Vector3.ZERO  # pitch, yaw, roll in radians
	var chest_rot := Vector3.ZERO
	var head_rot := Vector3.ZERO
	var grip := Vector3(-0.28, 1.05, 0.32)
	var blade := Vector3(0.1, 0.8, 0.5)
	var edge := Vector3(0, 0, 1)
	var shield := Vector3(0.16, 1.18, 0.42)
	var shield_face := Vector3(0.15, 0.05, 1)
	var foot_l := Vector3(0.15, 0, 0.26)
	var foot_r := Vector3(-0.17, 0, -0.26)
	var tilt := 0.0  # whole body, about the side axis
	var lift := 0.0
	var slide := 0.0  # whole body, along the facing
	var planted := 1.0
	var toes := 0.0  # right foot pulled up toward the shin, for kicks
	var arm := 0.0  # 1 frees the left hand from the haft

	func mixed(o: Pose, t: float) -> Pose:
		var p := Pose.new()
		p.hips = hips.lerp(o.hips, t)
		p.hips_rot = hips_rot.lerp(o.hips_rot, t)
		p.chest_rot = chest_rot.lerp(o.chest_rot, t)
		p.head_rot = head_rot.lerp(o.head_rot, t)
		p.grip = grip.lerp(o.grip, t)
		p.blade = _arc(blade, o.blade, t)
		p.edge = _arc(edge, o.edge, t)
		p.shield = shield.lerp(o.shield, t)
		p.shield_face = _arc(shield_face, o.shield_face, t)
		p.foot_l = foot_l.lerp(o.foot_l, t)
		p.foot_r = foot_r.lerp(o.foot_r, t)
		p.tilt = lerpf(tilt, o.tilt, t)
		p.lift = lerpf(lift, o.lift, t)
		p.slide = lerpf(slide, o.slide, t)
		p.planted = lerpf(planted, o.planted, t)
		p.toes = lerpf(toes, o.toes, t)
		p.arm = lerpf(arm, o.arm, t)
		return p

	static func _arc(a: Vector3, b: Vector3, t: float) -> Vector3:
		var x := a.normalized()
		var y := b.normalized()
		if x.dot(y) < -0.98:
			x = (x + Vector3(0.12, 0.1, 0.05)).normalized()
		return x.slerp(y, clampf(t, 0.0, 1.0)) if x.distance_squared_to(y) > 1e-8 else y


# Legs, cloak and landing.
var _stride := 0.0
var _torso := Vector2(0.2, 0.15)
var _elbow := {}
var _free := 0.0
var _depth := {}
var _ease := 1.0  # share of the way an elbow moves in this frame
var _hang := 0.0  # seconds since the feet left the ground
var _cloak := [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]
var _cloak_speed := [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]
var _last_vel := Vector3.ZERO

# The face: how much of each expression shows now.
const MOODS := ["blink", "anger", "pain", "shout"]
var _face: MeshInstance3D
var _parts: Array[MeshInstance3D] = []
var _mood := [0.0, 0.3, 0.0, 0.0]
var _next_blink := 1.5


func setup(duel: SkjaldDuel, id: String) -> void:
	_duel = duel
	fighter_id = id
	weapon_name = WEAPON[id]
	_tip_length = WEAPON_TIP[weapon_name]
	var body: Node3D = load("res://assets/%s.glb" % id).instantiate()
	add_child(body)
	skeleton = body.find_children("*", "Skeleton3D")[0]
	for mesh: MeshInstance3D in body.find_children("*", "MeshInstance3D"):
		_dress(mesh)
		if mesh.get_blend_shape_count() > 0:
			_face = mesh
		mesh.custom_aabb = AABB(Vector3(-6, -3, -6), Vector3(12, 8, 12))
	var gear: Node3D = load("res://assets/gear.glb").instantiate()
	weapon = _take(gear, weapon_name)
	if weapon_name == "sword":
		shield = _take(gear, "shield")
	javelin = _take(gear, "javelin")
	javelin.visible = false
	gear.free()

	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/fighters.json"))[id]
	for b in skeleton.get_bone_count():
		var bone := skeleton.get_bone_name(b).replace("_", ".")
		_bones[bone] = b
		_parents[bone] = skeleton.get_bone_parent(b)
	for bone: String in meta.bones:
		_rest[bone] = _v(meta.bones[bone])
	for side: String in ["L", "R"]:
		var g: Dictionary = meta.grip[side]
		var offset := _v(g.offset)
		var axis := _v(g.axis).normalized()
		var along := (offset - axis * offset.dot(axis)).normalized()
		_grip[side] = {"offset": offset, "frame": Basis(axis, along, axis.cross(along))}
		for limb: Array in [["upperarm", "forearm", "hand"], ["thigh", "shin", "foot"]]:
			var a: Vector3 = _rest[limb[0] + "." + side]
			var b: Vector3 = _rest[limb[1] + "." + side]
			var c: Vector3 = _rest[limb[2] + "." + side]
			_limbs[limb[0] + "." + side] = {"a": (b - a).length(), "b": (c - b).length(), "da": (b - a).normalized(), "db": (c - b).normalized()}
	_torso = Vector2(absf(_rest["upperarm.L"].x) - 0.01, 0.155 if id == "torvald" else 0.14)
	_pose = _guard()
	_shown = _pose


static func _v(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])


func _dress(mesh: MeshInstance3D) -> void:
	_parts.append(mesh)
	for i in mesh.mesh.get_surface_count():
		var source := mesh.mesh.surface_get_material(i)
		mesh.set_surface_override_material(i, FighterMaterials.get_material(source.resource_name, fighter_id))


func _take(gear: Node3D, item: String) -> Node3D:
	var n: MeshInstance3D = gear.find_child(item)
	n.get_parent().remove_child(n)
	n.owner = null
	add_child(n)
	_dress(n)
	return n


func reset() -> void:
	_last_state = ""
	_last_swing = -1
	_down = 0.0
	_dropped = false
	_shield_gone = false
	_victory = 0.0
	_flinch = Vector3.ZERO
	_flinch_speed = Vector3.ZERO
	for f: Foot in _feet:
		f.ready = false
	if shield:
		shield.visible = true
	_pose = _guard()
	_shown = _pose


# ---- reactions pushed in by events

func flinch(world_dir: Vector3, strength: float) -> void:
	var local := basis.inverse() * world_dir
	_flinch_speed += Vector3(local.z, local.x, -local.x) * strength


func recoil(strength: float) -> void:
	_recoil = maxf(_recoil, strength)


func lose_shield() -> void:
	_shield_gone = true
	if shield:
		shield.visible = false


# ---- per frame

func update_view(s: Dictionary, foe: Dictionary, dt: float, over: bool) -> void:
	_time += dt * _breath_rate
	position = s.pos
	rotation.y = s.yaw
	var state: String = s.state
	if state != _last_state or s.swing != _last_swing:
		# Attack start-ups blend fast enough that the first change shows within two frames.
		_blend = 0.0
		_last_state = state
		_last_swing = s.swing
	_breath_rate = 1.0 + 1.6 * (1.0 - s.stamina / 100.0)

	var target := _target(s, foe, over, dt)
	var speed := 16.0
	match state:
		"Active": speed = 60.0
		"Startup": speed = 26.0 if s.move < 0 or _duel.move_info(s.move).slot != "KICK" else 48.0
		"Hitstun", "Blockstun", "Parry", "Execution", "Grab", "Grabbed": speed = 30.0
		"Recovery": speed = 18.0
		"Knockdown", "Dead", "Launched": speed = 14.0
		"Idle", "Move": speed = 11.0
	_blend = minf(1.0, _blend + dt * 6.0)
	_shown = _shown.mixed(target, 1.0 - exp(-dt * speed))

	# In short steps: with one step per frame the spring blew up below about 12 FPS and threw the torso around.
	var steps := ceili(dt / (1.0 / 120.0))
	for i in steps:
		_flinch_speed += (-_flinch * 190.0 - _flinch_speed * 17.0) * dt / steps
		_flinch += _flinch_speed * dt / steps
	_flinch = _flinch.limit_length(0.45)
	_recoil = move_toward(_recoil, 0.0, dt * 5.0)
	if _hang > 0.0:
		_hang -= dt
	if s.pos.y > s.floor + 0.25:
		_hang = 0.22
	_solve(_shown, s, dt)
	for n in _parts:
		n.set_instance_shader_parameter("floor_y", s.floor)
		n.set_instance_shader_parameter("reach", 1.0 if s.floor < 0.5 else 0.35)
	_express(s, over, dt)


## Picks the expression for the moment and eases the face into it.
func _express(s: Dictionary, over: bool, dt: float) -> void:
	if _face == null:
		return
	var want := [0.0, 0.35, 0.0, 0.0]
	match s.state:
		"Startup", "Active", "Recovery":
			var info: Dictionary = _duel.move_info(s.move) if s.move >= 0 else {}
			var big: bool = info.get("class", "") in ["heavy", "riposte", "counter", "throw", "grab"] or info.get("slot", "") in ["KICK", "LAUNCH", "JH"]
			var cry := 0.0 if s.state == "Recovery" else (1.0 if s.state == "Active" else 0.35)
			want = [0.0, 1.0, 0.0, cry * (1.0 if big else 0.35)]
		"Charge", "Execution": want = [0.0, 1.0, 0.0, 0.9]
		"Grab": want = [0.0, 1.0, 0.0, 0.9 if s.frame > 32 else 0.25]
		"Block", "Parry", "Blockstun": want = [0.0, 1.0, 0.25 if s.state == "Blockstun" else 0.0, 0.0]
		"Hitstun", "Knockdown": want = [0.0, 0.0, 1.0, 0.0]
		"Launched", "Grabbed": want = [0.0, 0.0, 0.45, 0.75]
		"Dead", "Executed": want = [1.0 if s.frame > 30 else 0.0, 0.0, 0.0 if s.frame > 30 else 1.0, 0.18]
		_:
			if over:
				want = [0.0, 0.3, 0.0, 0.9]
			elif s.berserk > 0:
				want = [0.0, 1.0, 0.0, 0.3]
	_next_blink -= dt
	if _next_blink < 0.0:
		_next_blink = randf_range(1.6, 4.5)
	# Pain already narrows the eyes; both at once would push the lids too far.
	if _next_blink < 0.11:
		want[0] = 1.0
	want[0] = maxf(0.0, want[0] - want[2])
	for i in 4:
		_mood[i] = lerpf(_mood[i], want[i], 1.0 - exp(-dt * (45.0 if i == 0 else 22.0)))
		_face.set_blend_shape_value(i, _mood[i])


## The way the head points, for portraits.
func facing() -> Vector3:
	return (global_basis * (_global["head"] as Transform3D).basis * Vector3.BACK).normalized()


func _u(s: Dictionary, key: String) -> float:
	return clampf(s.frame / maxf(1.0, s[key]), 0.0, 1.0)


func _dir(yaw: float, pitch: float) -> Vector3:
	# Same convention as the simulation: positive yaw points to the fighter's right.
	return Vector3(-sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))


func _guard() -> Pose:
	var p := Pose.new()
	var breathe := sin(_time * 1.9)
	var sway := sin(_time * 0.83)
	if weapon_name == "sword":
		p.hips = Vector3(0.01 * sway, -0.085 + 0.006 * breathe, 0.0)
		p.hips_rot = Vector3(0.05, -0.42, 0)
		p.chest_rot = Vector3(0.12 + 0.015 * breathe, -0.36, 0)
		p.grip = Vector3(-0.34, 1.06 + 0.012 * breathe, 0.16)
		p.blade = Vector3(0.28, 0.72, 0.62)
		p.edge = Vector3(0.1, -0.5, 0.8)
		p.shield = Vector3(0.12, 1.17 + 0.01 * breathe, 0.42)
		p.shield_face = Vector3(0.12, 0.06, 1)
	elif weapon_name == "spear":
		p.hips = Vector3(0.014 * sway, -0.17 + 0.009 * breathe, 0.0)
		p.hips_rot = Vector3(0.08, -0.62, 0)
		p.chest_rot = Vector3(0.26 + 0.016 * breathe, -0.42, 0)
		p.head_rot.x = -0.05
		p.foot_l = Vector3(0.20, 0, 0.36)
		p.foot_r = Vector3(-0.22, 0, -0.38)
		p.grip = Vector3(-0.30, 0.98 + 0.014 * breathe, 0.12)
		p.blade = Vector3(0.24, 0.16, 0.95)
		p.edge = Vector3(0.1, -0.9, 0.2)
	else:
		p.hips = Vector3(0.012 * sway, -0.09 + 0.007 * breathe, 0)
		p.hips_rot = Vector3(0.06, -0.5, 0)
		p.chest_rot = Vector3(0.14 + 0.016 * breathe, -0.3, 0)
		p.grip = Vector3(-0.16, 1.06 + 0.012 * breathe, 0.30)
		p.blade = Vector3(0.42, 0.80, 0.34)
		p.edge = Vector3(0.1, -0.3, 0.9)
	return p


func _target(s: Dictionary, foe: Dictionary, over: bool, dt: float) -> Pose:
	var p := _guard()
	var state: String = s.state
	var local_vel: Vector3 = basis.inverse() * s.vel
	var speed := local_vel.length()
	if s.winded or s.exhaust > 0:
		p.chest_rot.x += 0.28
		p.grip.y -= 0.16
		p.shield.y -= 0.16
		p.hips.y -= 0.03
	if state in ["Move", "Idle"]:
		var run := clampf((speed - 2.6) / 3.0, 0.0, 1.0)
		p.chest_rot.x += 0.08 * clampf(local_vel.z / 3.0, -1, 1) + 0.22 * run
		p.hips_rot.y = lerpf(p.hips_rot.y, -0.1, run)
		p.hips.x += 0.02 * local_vel.x
		p.hips.y -= 0.02 * clampf(speed, 0, 2) - 0.018 * absf(sin(_phase))
		p.chest_rot.y += 0.07 * sin(_phase)
		if weapon_name == "spear":
			# Spear low behind, body thrown forward over the leading knee.
			p.grip = p.grip.lerp(Vector3(-0.44, 0.90, -0.12 + 0.12 * sin(_phase)), run)
			p.blade = Pose._arc(p.blade, Vector3(-0.30, -0.12, -0.95), run)
			p.shield = p.shield.lerp(Vector3(0.40, 1.06, 0.10 - 0.26 * sin(_phase)), run)
			p.arm = run
			p.chest_rot.x += 0.16 * run
			p.chest_rot.y -= 0.16 * sin(_phase) * run
		elif weapon_name == "dane_axe":
			p.grip = p.grip.lerp(Vector3(-0.24, 0.98, 0.26), run)
			p.blade = Pose._arc(p.blade, Vector3(0.45, 0.35, -0.82), run)
		else:
			# Blade trailing, shield tucked, body thrown forward.
			p.grip = p.grip.lerp(Vector3(-0.46, 0.86, -0.22 + 0.10 * sin(_phase)), run)
			p.blade = Pose._arc(p.blade, Vector3(-0.35, -0.05, -0.94), run)
			p.shield = p.shield.lerp(Vector3(0.36, 1.08, 0.26 - 0.05 * sin(_phase)), run)
			p.shield_face = Pose._arc(p.shield_face, Vector3(0.75, 0.1, 0.66), run)
		var sprint := clampf((local_vel.z - 4.0) / 4.0, 0.0, 1.0)
		p.chest_rot.x += 0.30 * sprint
		p.head_rot.x -= 0.22 * sprint
		p.hips.y -= 0.05 * sprint
		p.hips_rot.z -= clampf(local_vel.x * 0.035, -0.22, 0.22)
		p.chest_rot.z -= clampf(local_vel.x * 0.05, -0.32, 0.32)
	if s.broken == false and s.berserk > 0:
		p.chest_rot.x += 0.12
		p.head_rot.x -= 0.1
	match state:
		"Startup", "Active", "Recovery":
			if s.move >= 0:
				_attack(p, s)
			else:
				# The knees take the landing.
				var soak := sin(clampf(1.0 - s.frame / 12.0, 0.0, 1.0) * PI * 0.5) if _hang > 0.0 else 0.0
				p.hips.y -= 0.05 + 0.30 * soak
				p.chest_rot.x += 0.35 * soak
		"Block", "Blockstun": _block(p, s, state == "Blockstun")
		"Parry": _parry(p, s)
		"Dodge": _dodge(p, s)
		"Charge": _charge(p, s)
		"Breath":
			p.chest_rot = Vector3(0.34 + 0.07 * sin(_time * 3.2), -0.1, 0)
			p.head_rot.x = -0.15
			p.grip = Vector3(-0.33, 0.86, 0.12) if weapon_name == "sword" else Vector3(-0.1, 0.92, 0.3)
			p.blade = Vector3(-0.1, -0.75, 0.6) if weapon_name == "sword" else Vector3(0.3, 0.9, 0.1)
			p.shield = Vector3(0.36, 0.82, 0.2)
			p.shield_face = Vector3(0.7, 0.0, 0.7)
		"Jump": _jump(p, s, local_vel)
		"Hitstun":
			var k := 1.0 - _u(s, "stun")
			p.chest_rot += Vector3(-0.42 * k, 0.25 * k, 0.1 * k)
			p.head_rot.x = -0.3 * k
			p.hips += Vector3(0, -0.05 * k, -0.1 * k)
			p.grip += Vector3(-0.14, -0.05, -0.1) * k
			p.shield += Vector3(0.16, 0.06, -0.14) * k
			p.shield_face = Vector3(0.6 * k + 0.12, 0.25 * k, 1)
		"Stagger": _stagger(p, s)
		"Launched": _launched(p, s)
		"Knockdown", "Dead":
			p.planted = 0.0
			_fallen(p, s, state == "Dead")
		"Getup":
			var k := 1.0 - smoothstep(0.0, 1.0, s.frame / 24.0)
			p.hips.y -= 0.42 * k
			p.chest_rot.x += 0.75 * k
			p.tilt = -0.9 * k * k
		"Grab": _hoist(p, s)
		"Grabbed":
			# Carried on the back over the thrower's head, kicking.
			var up := smoothstep(10.0, 27.0, s.frame)
			var kick := sin(s.frame * 0.75)
			p.planted = 0.0
			p.tilt = -1.42 * up
			p.lift = 0.92 * up
			p.slide = 1.25 * up
			p.hips = Vector3(0, -0.04, -0.05)
			p.chest_rot = Vector3(lerpf(0.25, -0.35, up), 0.1 * kick, 0.10)
			p.head_rot = Vector3(lerpf(0.2, -0.45, up), 0.15 * kick, 0)
			p.foot_l = Vector3(0.16, 0.10 + 0.20 * up + 0.12 * kick * up, 0.10 + 0.22 * up)
			p.foot_r = Vector3(-0.15, 0.08 + 0.14 * up - 0.12 * kick * up, 0.04 + 0.12 * up)
			p.grip = Vector3(-0.56, 1.10 + 0.08 * kick, 0.16)
			p.blade = Vector3(-0.6, 0.5, 0.5)
			p.shield = Vector3(0.52, 1.12 - 0.08 * kick, 0.20)
			p.shield_face = Vector3(0.7, 0.2, 0.7)
			p.arm = 1.0
		"Execution": _execution(p, s)
	if over and state in ["Idle", "Move", "Recovery"]:
		_victory = minf(1.0, _victory + dt * 1.2)
		var up := smoothstep(0.0, 1.0, _victory)
		var cheer := _guard()
		cheer.grip = Vector3(-0.3, 1.95 + 0.03 * sin(_time * 5.0), 0.12)
		cheer.blade = Vector3(-0.08, 1, 0.12)
		cheer.chest_rot = Vector3(-0.16, -0.1, 0)
		cheer.head_rot.x = -0.2
		cheer.hips = Vector3(0, -0.02, 0)
		cheer.shield = Vector3(0.42, 1.2, 0.16)
		cheer.shield_face = Vector3(0.8, 0.1, 0.5)
		p = p.mixed(cheer, up)
	return p


func _attack(p: Pose, s: Dictionary) -> void:
	var m := _duel.move_info(s.move)
	var state: String = s.state
	var heavy: bool = m["class"] in ["heavy", "riposte"]
	var weight := 1.0 if heavy else 0.62
	if s.pos.y > 0.02:
		p.planted = 0.0
		p.foot_l = Vector3(0.12, 0.2, 0.2)
		p.foot_r = Vector3(-0.13, 0.22, -0.24)
	match m.slot:
		"KICK":
			_kick(p, s)
			return
		"GRAB":
			# Both hands shoot out for the collar while the back leg drives in.
			var r := _u(s, "startup") if state == "Startup" else (1.0 if state == "Active" else 1.0 - _u(s, "recovery"))
			var reach := r * r * (3.0 - 2.0 * r)
			p.arm = 1.0
			p.shield = p.shield.lerp(Vector3(0.14, 1.34, 0.72), reach)
			p.shield_face = Vector3(0.3, 0.5, 0.8)
			p.grip = p.grip.lerp(Vector3(-0.24, 1.26, 0.56), reach)
			p.blade = Pose._arc(p.blade, Vector3(-0.55, 0.75, -0.2), reach)
			p.chest_rot = p.chest_rot.lerp(Vector3(0.42, -0.10, 0), reach)
			p.hips += Vector3(0, -0.10, 0.20) * reach
			p.foot_l = p.foot_l.lerp(Vector3(0.18, 0, 0.52), reach)
			return
		"THROW":
			_hurl(p, s)
			return
		"BH":
			if m["class"] == "counter":
				var k := _u(s, "startup") if state == "Startup" else (1.0 if state == "Active" else 1.0 - _u(s, "recovery"))
				p.grip = p.grip.lerp(Vector3(-0.26, 1.62, 0.12), k)
				p.blade = Vector3(0.55, -0.12, 0.8)
				p.shield = p.shield.lerp(Vector3(0.3, 1.08, 0.3), k)
				p.shield_face = Vector3(0.5, 0.1, 0.85)
				p.hips.y -= 0.06 * k
				return

	var yaw0 := deg_to_rad(m.yaw0)
	var yaw1 := deg_to_rad(m.yaw1)
	var pit0 := deg_to_rad(m.pitch0)
	var pit1 := deg_to_rad(m.pitch1)
	var arc := absf(yaw1 - yaw0) + absf(pit1 - pit0)
	var thrust := arc < 0.5
	var bash: bool = m.id in ["SS_FH", "SS_RH"]
	var pivot := Vector3(0, m.pivot, 0)
	var spin := absf(yaw1 - yaw0) > 5.5

	var yaw := yaw0
	var pitch := pit0
	var extend := 1.0
	var lean := 0.0
	var follow := 0.0
	if state == "Startup":
		var t := _u(s, "startup")
		var wind := smoothstep(0.0, 0.55, t)
		var release := smoothstep(0.8, 1.0, t)
		var over := (1.0 - release) * wind
		yaw = yaw0 + signf(yaw0 - yaw1) * over * 0.55 * (0.0 if thrust else 1.0)
		pitch = pit0 + over * (0.35 if pit0 > pit1 else 0.12) * (0.0 if thrust else 1.0)
		extend = lerpf(0.12 if thrust else 0.62, 0.5 if thrust else 1.0, release)
		lean = -0.16 * weight * over + 0.1 * release
		var into := wind
		_place_weapon(p, m, pivot, yaw, pitch, extend, into, thrust)
		p.hips += Vector3(0, -0.05 * weight, -0.09 * weight * over + 0.08 * release) * into
	elif state == "Active":
		var u := _u(s, "active")
		yaw = lerpf(yaw0, yaw1, u)
		pitch = lerpf(pit0, pit1, u)
		extend = lerpf(0.5, 1.0, u) if thrust else 1.0
		lean = lerpf(0.1, 0.3, u) * weight
		_place_weapon(p, m, pivot, yaw, pitch, extend, 1.0, thrust)
		p.hips += Vector3(0, -0.07 * weight, 0.14 * weight)
	else:
		var t := _u(s, "recovery")
		follow = 1.0 - pow(1.0 - minf(1.0, t / 0.4), 2.0)
		yaw = yaw1 + signf(yaw1 - yaw0) * follow * 0.5 * (0.0 if thrust or spin else 1.0)
		pitch = pit1 - follow * (0.25 if pit0 > pit1 else 0.0)
		extend = lerpf(1.0, 0.55 if thrust else 0.8, follow)
		var back := smoothstep(0.38, 1.0, t)
		lean = lerpf(0.3, 0.0, back) * weight
		_place_weapon(p, m, pivot, yaw, pitch, extend, 1.0 - back, thrust)
		p.hips += Vector3(0, -0.07 * weight, 0.12 * weight) * (1.0 - back)

	var into_attack := 1.0
	if state == "Startup":
		into_attack = smoothstep(0.0, 0.5, _u(s, "startup"))
	elif state == "Recovery":
		into_attack = 1.0 - smoothstep(0.38, 1.0, _u(s, "recovery"))
	# The torso leads the blade; a spinning cut carries the hips all the way around.
	var turn := clampf(-yaw * 0.55, -1.0, 1.0)
	if thrust:
		turn = lerpf(-0.75, 0.55, clampf((extend - 0.12) / 0.88, 0, 1))
	p.chest_rot = p.chest_rot.lerp(Vector3(0.14 + lean + maxf(0.0, -pitch) * 0.35 - maxf(0.0, pitch) * 0.12, turn, clampf(yaw * 0.08, -0.12, 0.12)), into_attack)
	p.hips_rot = p.hips_rot.lerp(Vector3(0.05 + lean * 0.4, turn * 0.45, 0), into_attack)
	p.head_rot.x = -lean * 0.5 * into_attack
	if shield and not bash:
		p.shield = p.shield.lerp(Vector3(0.36, 1.1, 0.22), into_attack * (0.4 + 0.6 * weight))
		p.shield_face = Pose._arc(p.shield_face, Vector3(0.75, 0.05, 0.65), into_attack * (0.4 + 0.6 * weight))
	elif bash:
		var punch := 0.0
		if state == "Startup":
			punch = -0.3 + 1.0 * smoothstep(0.75, 1.0, _u(s, "startup"))
		elif state == "Active":
			punch = 1.0
		else:
			punch = 1.0 - smoothstep(0.15, 0.7, _u(s, "recovery"))
		p.shield = Vector3(0.08, 1.28, 0.42 + 0.34 * punch)
		p.shield_face = Vector3(0.05, 0.1, 1)
		p.chest_rot = Vector3(0.2 + 0.12 * punch, -0.7, 0)
		p.grip = p.grip.lerp(Vector3(-0.42, 1.2, -0.05), into_attack)
		p.blade = Vector3(-0.1, 0.8, -0.3)


func _place_weapon(p: Pose, m: Dictionary, pivot: Vector3, yaw: float, pitch: float, extend: float, amount: float, thrust: bool) -> void:
	var dir := _dir(yaw, pitch)
	var hold := maxf(0.16, extend * m.reach - _tip_length)
	if thrust:
		hold = lerpf(0.0, m.reach - _tip_length, clampf((extend - 0.12) / 0.88, 0.0, 1.0))
	var grip := pivot + dir * hold
	grip.x -= 0.13 * (1.0 - clampf(hold, 0.0, 1.0) * 0.5)
	var sweep := _dir(yaw + 0.1 * signf(deg_to_rad(m.yaw1 - m.yaw0)), pitch + 0.1 * signf(m.pitch1 - m.pitch0)) - dir
	if sweep.length() < 0.01:
		sweep = Vector3(0, -1, 0)
	p.grip = p.grip.lerp(grip, amount)
	p.blade = Pose._arc(p.blade, dir, amount)
	p.edge = Pose._arc(p.edge, sweep, amount)


## Front kick: the knee comes up first with the shin folded under it, then the leg snaps out straight
## with the toes pulled back, so the ball of the foot lands. It folds again before it comes down.
func _kick(p: Pose, s: Dictionary) -> void:
	var knee := 0.0
	var snap := 0.0
	if s.state == "Startup":
		var t := _u(s, "startup")
		knee = smoothstep(0.0, 0.42, t)
		snap = smoothstep(0.52, 0.86, t)
	elif s.state == "Active":
		knee = 1.0
		snap = 1.0
	else:
		var t := _u(s, "recovery")
		snap = 1.0 - smoothstep(0.12, 0.42, t)
		knee = 1.0 - smoothstep(0.45, 0.92, t)
	p.planted = 0.0
	p.arm = knee
	p.toes = knee
	var folded := Vector3(-0.07, 0.66, 0.20)
	var out := Vector3(-0.03, 1.36, 0.88)
	p.foot_r = p.foot_r.lerp(folded, knee).lerp(out, snap)
	p.foot_l = p.foot_l.lerp(Vector3(0.07, 0, 0.03), knee)
	p.hips = p.hips.lerp(Vector3(0.05, 0.0, 0.05 + 0.04 * snap), knee)
	p.hips_rot = p.hips_rot.lerp(Vector3(-0.12 - 0.34 * snap, 0.22, 0.05), knee)
	p.chest_rot = p.chest_rot.lerp(Vector3(0.10 - 0.68 * snap, -0.12 - 0.22 * snap, 0.0), knee)
	p.head_rot.x = 0.30 * snap
	p.grip = p.grip.lerp(Vector3(-0.34, 1.22, 0.24 - 0.12 * snap), knee)
	p.blade = Pose._arc(p.blade, Vector3(-0.30, 0.90, -0.15), knee)
	p.shield = p.shield.lerp(Vector3(0.30, 1.30, 0.34 - 0.10 * snap), knee)
	p.shield_face = Pose._arc(p.shield_face, Vector3(0.6, 0.1, 0.8), knee)


## Javelin throw: arm cocked behind the ear, the free hand aims, then hip, chest and arm whip through.
func _hurl(p: Pose, s: Dictionary) -> void:
	var cock := 0.0
	var whip := 0.0
	if s.state == "Startup":
		var t := _u(s, "startup")
		cock = smoothstep(0.0, 0.5, t)
		whip = smoothstep(0.78, 1.0, t)
	elif s.state == "Active":
		cock = 1.0
		whip = 1.0
	else:
		cock = 1.0 - smoothstep(0.35, 1.0, _u(s, "recovery"))
		whip = 1.0
	p.arm = cock
	p.foot_l = p.foot_l.lerp(Vector3(0.16, p.foot_l.y, 0.50), cock)
	p.foot_r = p.foot_r.lerp(Vector3(-0.18, p.foot_r.y + 0.05 * whip, -0.42 + 0.10 * whip), cock)
	p.hips = p.hips.lerp(Vector3(0, -0.14, -0.14).lerp(Vector3(0, -0.12, 0.20), whip), cock)
	p.hips_rot = p.hips_rot.lerp(Vector3(-0.06, -0.80, 0).lerp(Vector3(0.18, 0.25, 0), whip), cock)
	p.chest_rot = p.chest_rot.lerp(Vector3(-0.26, -1.05, 0.10).lerp(Vector3(0.52, 0.62, 0), whip), cock)
	p.grip = p.grip.lerp(Vector3(-0.42, 1.66, -0.36).lerp(Vector3(-0.02, 1.36, 0.70), whip), cock)
	p.blade = Pose._arc(p.blade, Vector3(0.10, 0.12, 1.0).lerp(Vector3(0.05, -0.45, 1.0), whip), cock)
	p.shield = p.shield.lerp(Vector3(0.10, 1.48, 0.62).lerp(Vector3(0.44, 1.02, -0.06), whip), cock)
	p.shield_face = Pose._arc(p.shield_face, Vector3(0.9, 0.2, 0.3), cock)


## Takes hold, sinks, drives the opponent overhead and hurls them away.
func _hoist(p: Pose, s: Dictionary) -> void:
	var f: float = s.frame
	var up := smoothstep(10.0, 27.0, f)
	var fling := smoothstep(35.0, 40.0, f)
	var done := smoothstep(44.0, 54.0, f)
	var sink := sin(clampf(f / 14.0, 0.0, 1.0) * PI)
	p.arm = 1.0 - done
	p.foot_l = Vector3(0.22, 0, 0.30 + 0.14 * fling)
	p.foot_r = Vector3(-0.22, 0, -0.26)
	p.hips = p.hips.lerp(Vector3(0, -0.10 - 0.22 * sink + 0.07 * up - 0.10 * fling, 0.02 + 0.12 * fling), 1.0 - done)
	p.hips_rot = p.hips_rot.lerp(Vector3(0.05, -0.1, 0), 1.0 - done)
	p.chest_rot = p.chest_rot.lerp(Vector3(0.40 * sink - 0.24 * up, 0.0, 0).lerp(Vector3(0.62, 0.0, 0), fling), 1.0 - done)
	p.head_rot.x = -0.30 * up * (1.0 - fling)
	p.shield = p.shield.lerp(Vector3(0.18, 1.28, 0.50).lerp(Vector3(0.24, 1.96, 0.10), up).lerp(Vector3(0.24, 1.26, 0.70), fling), 1.0 - done)
	p.shield_face = Pose._arc(p.shield_face, Vector3(0.8, 0.4, 0.2), 1.0 - done)
	p.grip = p.grip.lerp(Vector3(-0.22, 1.24, 0.48).lerp(Vector3(-0.26, 1.96, 0.08), up).lerp(Vector3(-0.22, 1.22, 0.68), fling), 1.0 - done)
	p.blade = Pose._arc(p.blade, Vector3(-0.75, 0.30, -0.35), 1.0 - done)


func _block(p: Pose, s: Dictionary, stunned: bool) -> void:
	var shock := 0.0
	if stunned:
		shock = 1.0 - _u(s, "stun")
	p.hips.y -= 0.06 + 0.04 * shock
	p.hips.z -= 0.07 * shock
	p.chest_rot = Vector3(0.24 + 0.1 * shock, -0.42, 0)
	p.head_rot.x = 0.12
	if shield and not _shield_gone:
		p.shield = Vector3(0.05, 1.29 + 0.03 * shock, 0.43 - 0.13 * shock)
		p.shield_face = Vector3(0.05, 0.12 + 0.25 * shock, 1)
		p.grip = Vector3(-0.36, 1.2, 0.05)
		p.blade = Vector3(0.1, 0.85, 0.4)
	elif weapon_name == "sword":
		p.grip = Vector3(-0.22, 1.12, 0.42)
		p.blade = Vector3(0.55, 0.8, 0.1)
	else:
		p.grip = Vector3(-0.02, 1.32, 0.46 - 0.12 * shock)
		p.blade = Vector3(0.92, 0.34, 0.1)
		p.edge = Vector3(0, 0.1, 1)


func _parry(p: Pose, s: Dictionary) -> void:
	var t: float = s.frame / 10.0
	var snap := sin(clampf(t, 0.0, 1.0) * PI)
	_block(p, s, false)
	p.shield += Vector3(-0.04, 0.05, 0.2 * snap)
	p.shield_face = Vector3(-0.35 * snap, 0.2, 1)
	if weapon_name == "dane_axe":
		p.grip += Vector3(-0.05, 0.1, 0.12) * snap
	p.chest_rot.y += 0.3 * snap


func _stagger(p: Pose, s: Dictionary) -> void:
	var k := 1.0 - smoothstep(0.7, 1.0, _u(s, "stun"))
	var reel := sin(s.frame * 0.16)
	var deep := 1.0 if s.broken else 0.6
	p.hips += Vector3(0.05 * reel, -0.13 * deep, -0.06) * k
	p.chest_rot = p.chest_rot.lerp(Vector3(0.5 * deep + 0.06 * reel, 0.2 * reel, 0.14 * reel), k)
	p.head_rot = Vector3(0.28, 0.2 * reel, 0.1 * reel) * k
	p.grip = p.grip.lerp(Vector3(-0.42, 0.82, 0.1), k)
	p.blade = Pose._arc(p.blade, Vector3(-0.3, -0.62, 0.7), k)
	p.shield = p.shield.lerp(Vector3(0.48, 0.92, 0.1), k)
	p.shield_face = Pose._arc(p.shield_face, Vector3(0.9, -0.1, 0.4), k)


## Thrown into the air: arched back over the blow, limbs trailing, folding again with every new hit.
func _launched(p: Pose, s: Dictionary) -> void:
	var fold := exp(-s.frame * 0.16)
	var arch := smoothstep(0.0, 16.0, s.frame)
	var flail := sin(_time * 9.0)
	p.planted = 0.0
	p.tilt = -0.35 - 0.75 * arch
	p.lift = 0.15 * arch
	p.hips = Vector3(0, 0.0, 0)
	p.hips_rot = Vector3(0.15, 0.2, 0.0)
	p.chest_rot = Vector3(0.65 * fold - 0.45 * arch, 0.25 * fold, 0.10 * flail)
	p.head_rot = Vector3(0.35 * fold - 0.35 * arch, 0.1 * flail, 0)
	p.foot_l = Vector3(0.16, 0.18 + 0.05 * flail, 0.30)
	p.foot_r = Vector3(-0.15, 0.10 - 0.05 * flail, -0.04)
	p.grip = Vector3(-0.60, 1.22 + 0.05 * flail, 0.10)
	p.blade = Vector3(-0.6, 0.65, 0.35)
	p.shield = Vector3(0.56, 1.18 - 0.05 * flail, 0.14)
	p.shield_face = Vector3(0.7, 0.2, 0.7)


## Squat, stretch, tuck at the top, reach for the ground.
func _jump(p: Pose, s: Dictionary, vel: Vector3) -> void:
	if s.jumps == 1 and s.frame < 3.0:
		p.hips.y -= 0.34
		p.chest_rot.x += 0.45
		p.grip += Vector3(-0.10, -0.25, -0.30)
		p.shield += Vector3(0.12, -0.25, -0.20)
		return
	p.planted = 0.0
	var rise := clampf(s.vel.y / 14.0, -1.0, 1.0)
	var up := maxf(0.0, rise)
	var down := maxf(0.0, -rise)
	var tuck := 1.0 - smoothstep(0.0, 0.7, absf(rise))
	var ahead := clampf(vel.z / 7.0, -1.0, 1.0)
	p.hips.y = 0.02
	p.foot_l = Vector3(0.13, 0.05 + 0.42 * tuck + 0.22 * up, 0.16 + 0.22 * tuck * ahead + 0.12 * down)
	p.foot_r = Vector3(-0.14, 0.02 + 0.30 * tuck, -0.30 * ahead - 0.18 * up - 0.10 * tuck)
	p.chest_rot = Vector3(0.12 + 0.30 * tuck * maxf(0.2, ahead) - 0.12 * up, -0.25, -0.06 * vel.x)
	p.hips_rot = Vector3(0.10 * ahead, -0.2, -0.04 * vel.x)
	p.head_rot.x = 0.25 * down
	if weapon_name == "sword":
		p.grip = Vector3(-0.50, 1.22 + 0.22 * down, -0.02 - 0.12 * up)
		p.blade = Vector3(-0.35, 0.55, -0.55)
		p.shield = Vector3(0.42, 1.16 + 0.12 * down, 0.26)
		p.shield_face = Vector3(0.7, 0.1, 0.7)
	else:
		p.grip = Vector3(-0.24, 1.28 + 0.12 * down, 0.30)
		p.blade = Vector3(0.35, 0.6, -0.55)


## A flat, fast burst: the body leans into the travel and the legs trail.
func _dodge(p: Pose, s: Dictionary) -> void:
	var dir: Vector3 = basis.inverse() * s.dodge_dir
	var t: float = clampf(s.frame / 14.0, 0.0, 1.0)
	var push := sin(pow(t, 0.7) * PI)
	p.planted = 0.0
	p.hips += Vector3(dir.x * 0.06, -0.20 * push, dir.z * 0.06)
	p.chest_rot = Vector3(0.12 + 0.55 * dir.z * push, -0.3 * dir.x, -0.55 * dir.x * push)
	p.hips_rot = Vector3(0.22 * dir.z * push, 0.0, -0.30 * dir.x * push)
	p.head_rot.x = -0.25 * dir.z * push
	var trail := Vector3(dir.x, 0, dir.z) * -0.40 * push
	p.foot_l = Vector3(0.14, 0.05 * push, 0.18) + trail * (0.35 if dir.x > 0.0 else 1.0) + Vector3(0, 0.12, 0) * push
	p.foot_r = Vector3(-0.15, 0.02, -0.16) + trail * (1.0 if dir.x > 0.0 else 0.35) + Vector3(0, 0.03, 0) * push
	if weapon_name == "spear":
		p.grip = Vector3(-0.44, 0.92, -0.10 * dir.z)
		p.blade = Vector3(-0.35, 0.05, -0.9)
		p.shield = Vector3(0.42, 0.98, -0.20 * dir.z)
		p.arm = 1.0
	elif weapon_name == "sword":
		p.grip = Vector3(-0.46, 0.94, -0.16 * dir.z)
		p.blade = Vector3(-0.3, 0.05, -0.9)
		p.shield = Vector3(0.36, 1.12, 0.30)
		p.shield_face = Vector3(0.6, 0.1, 0.8)


func _charge(p: Pose, s: Dictionary) -> void:
	var t := smoothstep(2.0, 9.0, s.frame)
	p.chest_rot = Vector3(lerpf(0.05, 0.5, t), -0.35, 0)
	p.head_rot.x = -0.35 * t
	p.hips += Vector3(0, -0.09, 0.1) * t
	if shield:
		p.shield = Vector3(0.06, 1.3, 0.46)
		p.shield_face = Vector3(0.05, 0.1, 1)
		p.grip = Vector3(-0.42, 1.05, -0.2)
		p.blade = Vector3(-0.25, 0.2, -0.8)
	else:
		p.grip = Vector3(-0.32, 1.1, 0.06)
		p.blade = Vector3(-0.35, 0.62, -0.66)


func _fallen(p: Pose, s: Dictionary, dead: bool) -> void:
	var t: float = s.frame / (34.0 if dead else 16.0)
	var fall := clampf(t * t, 0.0, 1.0)
	p.tilt = -1.5 * fall
	p.lift = 0.13 * fall
	p.hips = Vector3(0, -0.05 - 0.05 * sin(fall * PI), 0)
	p.hips_rot = Vector3(0, 0.08, 0)
	p.chest_rot = Vector3(0.05, 0.1, 0.05)
	p.head_rot = Vector3(-0.1 if dead else 0.3, 0.5 if dead else 0.0, 0) * fall
	p.foot_l = Vector3(0.2, 0.02, 0.16 + 0.12 * fall)
	p.foot_r = Vector3(-0.18, 0.05, -0.05 + 0.02 * fall)
	p.grip = Vector3(-0.62, 1.0, -0.05).lerp(Vector3(-0.66, 0.98, -0.02), fall)
	p.blade = Vector3(-0.7, 0.75, 0.05)
	p.shield = Vector3(0.55, 1.06, 0.14)
	p.shield_face = Vector3(0.3, 0.05, 1)


func _execution(p: Pose, s: Dictionary) -> void:
	var f: float = s.frame
	if s.performer:
		var open := smoothstep(8.0, 34.0, f) * (1.0 - smoothstep(44.0, 62.0, f))
		var wind := smoothstep(52.0, 80.0, f) * (1.0 - smoothstep(90.0, 95.0, f))
		var strike := smoothstep(90.0, 95.0, f) * (1.0 - smoothstep(126.0, 150.0, f))
		if weapon_name == "sword":
			p.shield += Vector3(0.0, 0.18, 0.22) * open
			p.shield_face = Pose._arc(p.shield_face, Vector3(-0.2, -0.7, 0.7), open)
			p.chest_rot = p.chest_rot.lerp(Vector3(0.1, -0.95, 0), wind).lerp(Vector3(0.34, 0.5, 0), strike)
			p.grip = p.grip.lerp(Vector3(-0.42, 1.2, -0.22), wind).lerp(Vector3(-0.06, 1.2, 0.62), strike)
			p.blade = Pose._arc(Pose._arc(p.blade, Vector3(0.18, 0.02, 1), wind), Vector3(0.05, -0.06, 1), strike)
			p.shield = p.shield.lerp(Vector3(0.42, 1.12, 0.1), strike)
			p.hips += Vector3(0, -0.1, -0.12) * wind + Vector3(0, -0.12, 0.22) * strike
		else:
			p.grip = p.grip.lerp(Vector3(-0.05, 1.15, 0.6), open)
			p.blade = Pose._arc(p.blade, Vector3(0.9, 0.3, -0.2), open)
			p.chest_rot = p.chest_rot.lerp(Vector3(0.2, 0.7, 0), open).lerp(Vector3(-0.3, -0.2, 0), wind).lerp(Vector3(0.62, 0.1, 0), strike)
			p.grip = p.grip.lerp(Vector3(-0.12, 1.98, 0.02), wind).lerp(Vector3(-0.06, 0.98, 0.62), strike)
			p.blade = Pose._arc(Pose._arc(p.blade, Vector3(-0.05, 0.6, -0.8), wind), Vector3(0.02, 0.02, 1), strike)
			p.edge = Pose._arc(p.edge, Vector3(0, -1, 0.1), maxf(wind, strike))
			p.hips += Vector3(0, 0.03, -0.04) * wind + Vector3(0, -0.2, 0.18) * strike
	else:
		var reel := smoothstep(20.0, 40.0, f)
		var pierced := smoothstep(94.0, 99.0, f)
		var knees := smoothstep(34.0, 58.0, f) if s.kneel else pierced * 0.55
		p.hips += Vector3(0, -0.46 * knees, -0.05 - 0.12 * pierced)
		p.foot_l = p.foot_l.lerp(Vector3(0.18, 0, 0.12), knees)
		p.foot_r = p.foot_r.lerp(Vector3(-0.2, 0, -0.42), knees)
		p.chest_rot = Vector3(-0.22 * reel + 0.5 * pierced, 0.2 * reel, 0.08 * sin(f * 0.1))
		p.head_rot = Vector3(-0.2 * reel + 0.5 * pierced, 0, 0.1)
		p.grip = p.grip.lerp(Vector3(-0.5, 0.84, 0.06), reel)
		p.blade = Pose._arc(p.blade, Vector3(-0.4, -0.7, 0.5), reel)
		p.shield = p.shield.lerp(Vector3(0.52, 0.9, 0.05), reel)
		p.shield_face = Pose._arc(p.shield_face, Vector3(1, 0, 0.2), reel)


# ---- feet

func _step_feet(p: Pose, s: Dictionary, dt: float) -> Array[Vector3]:
	_planted = p.planted
	var vel: Vector3 = s.vel + s.push * 0.6
	var state: String = s.state
	if state == "Charge" and s.frame > 7.0:
		vel = basis.z * 9.0
	elif state == "Dodge" and s.frame < 15.0:
		vel = s.dodge_dir * 6.0
	elif state in ["Startup", "Active"]:
		vel += basis.z * 1.4
	var speed := vel.length()
	_phase += dt * (3.0 + speed * 2.3) if speed > 0.4 else 0.0
	var home := [p.foot_l, p.foot_r]
	if speed > 4.2 and p.planted > 0.5 and state in ["Move", "Idle", "Charge"]:
		return _run_feet(vel, speed, dt)
	var out: Array[Vector3] = []
	var span := clampf(0.26 - speed * 0.02, 0.11, 0.24)
	for i in 2:
		var f: Foot = _feet[i]
		var other: Foot = _feet[1 - i]
		var want: Vector3 = global_transform * Vector3(home[i].x, 0, home[i].z)
		if speed > 3.0:
			# Running narrows the stance onto one line.
			var fwd := vel.normalized()
			var side := Vector3(fwd.z, 0, -fwd.x)
			want = position + side * (0.09 if i == 0 else -0.09) * signf(side.dot(basis.x) + 0.001)
		if not f.ready:
			f.at = want
			f.to = want
			f.t = 1.0
			f.yaw = rotation.y
			f.ready = true
		var lead := want + vel * (span * 0.95 + 0.04)
		var off := (f.at - want).slide(Vector3.UP).length()
		var limit := 0.10 + minf(0.24, speed * 0.05)
		if f.t >= 1.0 and off > limit and (other.t >= 0.55 or off > 0.75) and p.planted > 0.5:
			var other_off := (other.at - out[0]).length() if i == 1 else 0.0
			if other.t >= 1.0 or other_off < 9.0:
				f.from = f.at
				f.t = 0.0
				f.span = span
		elif f.t >= 1.0 and off > 0.40 and p.planted > 0.5:
			# Left too far behind: a quick step now, or the body would sink into a split.
			f.from = f.at
			f.t = 0.0
			f.span = 0.10
		if f.t < 1.0:
			f.t = minf(1.0, f.t + dt / f.span)
			f.to = lead if f.t < 0.7 else f.to
			var e := smoothstep(0.0, 1.0, f.t)
			f.at = f.from.lerp(f.to, e)
			f.lifted = sin(f.t * PI) * clampf(0.05 + speed * 0.022, 0.05, 0.2)
			f.yaw = lerp_angle(f.yaw, rotation.y, e)
			if f.t >= 1.0:
				Sfx.step(f.to, speed)
		else:
			f.lifted = 0.0
		if p.planted < 0.5:
			f.at = global_transform * Vector3(home[i].x, 0, home[i].z)
			f.yaw = rotation.y
			f.t = 1.0
		var local := to_local(f.at)
		local.y = -(position.y - s.floor) * p.planted + f.lifted
		out.append(Vector3(home[i]).lerp(local, p.planted))
	return out


## A run is one cycle: each foot sweeps back at exactly the ground speed, then swings through high.
func _run_feet(vel: Vector3, speed: float, dt: float) -> Array[Vector3]:
	const STANCE := 0.34
	var period := clampf(3.0 / speed, 0.36, 0.56)
	var before := _stride
	_stride = fmod(_stride + dt / period, 1.0)
	_phase = _stride * TAU
	var fwd := vel / speed
	var reach := speed * period * STANCE
	var side := basis.x
	var out: Array[Vector3] = []
	for i in 2:
		var f: Foot = _feet[i]
		var u := fmod(_stride + 0.5 * i, 1.0)
		var along := 0.0
		if u < STANCE:
			along = (0.5 - u / STANCE) * reach
			f.lifted = 0.0
			if fmod(before + 0.5 * i, 1.0) > u:
				Sfx.step(position, speed)
		else:
			var w := (u - STANCE) / (1.0 - STANCE)
			along = (smoothstep(0.0, 1.0, w) - 0.5) * reach
			f.lifted = sin(pow(w, 0.75) * PI) * clampf(speed * 0.05, 0.2, 0.42)
		f.t = 0.99  # hands over to stepping at the next stop
		f.span = 0.16
		f.at = position + fwd * (along + 0.05) + side * (0.09 if i == 0 else -0.09)
		f.from = f.at
		f.to = f.at
		f.yaw = lerp_angle(f.yaw, atan2(fwd.x, fwd.z) if fwd.dot(basis.z) > -0.3 else rotation.y, minf(1.0, dt * 14.0))
		f.ready = true
		var local := to_local(f.at)
		local.y = f.lifted
		out.append(local)
	return out


## For tests: how deep the elbows and wrists sit inside the torso, 0 to 1.
func arm_depth() -> float:
	var deep := 0.0
	for side: String in ["L", "R"]:
		for joint: String in ["forearm.", "hand."]:
			deep = maxf(deep, _depth.get(joint + side, 0.0))
	return deep


## For tests: whether a foot carries weight, and where its bone is.
func foot_planted(i: int) -> bool:
	return _feet[i].t >= 1.0 and _planted > 0.99


func foot_world(i: int) -> Vector3:
	var bone := skeleton.find_bone("foot.L" if i == 0 else "foot.R")
	return skeleton.global_transform * skeleton.get_bone_global_pose(bone).origin


# ---- skeleton

func _place(bone: String, frame: Basis, origin: Vector3) -> void:
	_global[bone] = Transform3D(frame, origin)


func _child(bone: String, parent: String) -> Vector3:
	return _global[parent] * (_rest[bone] - _rest[parent])


static func _euler(r: Vector3) -> Basis:
	return Basis(Vector3.UP, r.y) * Basis(Vector3.RIGHT, r.x) * Basis(Vector3.BACK, r.z)


static func _aim(from: Vector3, to: Vector3) -> Basis:
	var d := from.dot(to)
	if d > 0.99999:
		return Basis.IDENTITY
	if d < -0.9999:
		return Basis(from.cross(Vector3(0.3, 0.9, 0.2)).normalized(), PI)
	return Basis(from.cross(to).normalized(), acos(clampf(d, -1, 1)))


## Places the two bones of a limb. Returns the end position that could be reached.
func _limb(upper: String, lower: String, start: Vector3, goal: Vector3, pole: Vector3, twist: Basis) -> Vector3:
	var l: Dictionary = _limbs[upper]
	var to := goal - start
	var dist := clampf(to.length(), absf(l.a - l.b) + 0.02, (l.a + l.b) * 0.998)
	var dir := to.normalized()
	var bend := (pole - dir * pole.dot(dir)).normalized()
	var cosine: float = clampf((l.a * l.a + dist * dist - l.b * l.b) / (2.0 * l.a * dist), -1, 1)
	var joint: Vector3 = start + dir * (l.a * cosine) + bend * (l.a * sqrt(1.0 - cosine * cosine))
	var end := start + dir * dist
	_place(upper, _aim(twist * l.da, (joint - start).normalized()) * twist, start)
	_place(lower, _aim(twist * l.db, (end - joint).normalized()) * twist, joint)
	return end


func _hand(side: String, grip: Vector3, axis: Vector3, along_hint: Vector3) -> Transform3D:
	var g: Dictionary = _grip[side]
	var x := axis.normalized()
	var y := (along_hint - x * along_hint.dot(x)).normalized()
	var frame := Basis(x, y, x.cross(y)) * (g.frame as Basis).inverse()
	return Transform3D(frame, grip - frame * (g.offset as Vector3))


## How far a point lies inside the torso (0 outside), measured in the frame of the chest.
func _inside(at: Vector3, chest: Basis, wide: float) -> float:
	var q := chest.inverse() * (at - (_global["chest"] as Transform3D).origin)
	if q.y > 0.30 or q.y < -0.42:
		return 0.0
	return maxf(0.0, 1.0 - Vector2(q.x / (_torso.x * wide), (q.z - 0.01) / (_torso.y * wide)).length())


## Moves a point out of the torso, toward the front or the side it is on.
func _clear(at: Vector3, chest: Basis, side: float) -> Vector3:
	var origin: Vector3 = (_global["chest"] as Transform3D).origin
	var q := chest.inverse() * (at - origin)
	if q.y > 0.34 or q.y < -0.45:
		return at
	var a := _torso.x + 0.05
	var b := _torso.y + 0.07
	var l := Vector2(q.x / a, q.z / b)
	if l.length() >= 1.0:
		return at
	l = (l + Vector2(side * 0.25, 0.25 if q.z > -0.05 else -0.1)).normalized()
	return origin + chest * Vector3(l.x * a, q.y, l.y * b)


func _arm(side: String, grip: Vector3, axis: Vector3, along_hint: Vector3, chest: Basis) -> Vector3:
	var out := 1.0 if side == "L" else -1.0
	var clav := "clavicle." + side
	# The shoulder girdle follows a raised or far reaching arm, or the sleeve would fold at the armpit.
	var rest_out := chest * Vector3(out, -0.25, 0.05).normalized()
	var toward := (grip - _child("upperarm." + side, "chest")).normalized()
	var raise_ := 0.10 + 0.34 * smoothstep(-0.1, 0.9, (chest.inverse() * toward).y)
	var girdle := Basis.IDENTITY.slerp(_aim(rest_out, toward), raise_) * chest
	_place(clav, girdle, _child(clav, "chest"))
	var shoulder := _child("upperarm." + side, clav)
	# Shoulders follow far reaches a little instead of leaving a straight, locked arm.
	var hint := along_hint if along_hint != Vector3.ZERO else (grip - shoulder - chest * Vector3(out * 0.25, -0.25, -0.1))
	var hand := _hand(side, _clear(grip, chest, out), axis, hint)
	hand.origin = _clear(hand.origin, chest, out)
	var l: Dictionary = _limbs["upperarm." + side]
	var reach: float = l.a + l.b
	var over := (hand.origin - shoulder).length() - reach * 0.93
	if over > 0.0:
		var shift := (hand.origin - shoulder).normalized() * minf(over, 0.09)
		_global[clav] = Transform3D(girdle, _global[clav].origin + shift)
		shoulder += shift
	# Swing the elbow around the line from shoulder to hand until the arm is clear of the body.
	var dir := (hand.origin - shoulder).normalized()
	var dist: float = clampf((hand.origin - shoulder).length(), absf(l.a - l.b) + 0.02, reach * 0.998)
	var cosine: float = clampf((l.a * l.a + dist * dist - l.b * l.b) / (2.0 * l.a * dist), -1.0, 1.0)
	var rest := chest * Vector3(out * 0.75, -0.9, -0.35)
	rest = (rest - dir * rest.dot(dir)).normalized()
	var pole := rest
	var best := INF
	for turn: float in [0.0, 0.4, -0.4, 0.8, -0.8, 1.25, -1.25, 1.7, -1.7]:
		var bend := rest.rotated(dir, turn)
		var elbow: Vector3 = shoulder + dir * (l.a * cosine) + bend * (l.a * sqrt(1.0 - cosine * cosine))
		var cost: float = absf(turn) * 0.03 + _inside(elbow, chest, 1.12) * 2.0 + _inside(elbow.lerp(hand.origin, 0.5), chest, 1.12) * 2.0 \
			+ _inside(elbow.lerp(shoulder, 0.35), chest, 0.95)
		if _elbow.has(side):
			cost += (1.0 - bend.dot(_elbow[side])) * 0.05  # stay with the last choice rather than flip between two
		if cost < best:
			best = cost
			pole = bend
	_elbow[side] = pole if not _elbow.has(side) else (_elbow[side] as Vector3).slerp(pole, _ease) if (_elbow[side] as Vector3).dot(pole) > -0.9 else pole
	if (_elbow[side] as Vector3).length() < 0.2:
		_elbow[side] = pole
	var end := _limb("upperarm." + side, "forearm." + side, shoulder, hand.origin, _elbow[side], chest)
	_depth["hand." + side] = _inside(end, chest, 1.0)
	_depth["forearm." + side] = _inside((_global["forearm." + side] as Transform3D).origin, chest, 1.0)
	hand.origin = end
	_place("hand." + side, hand.basis, end)
	# The forearm takes half of the wrist's twist, as the two bones in it do. Otherwise the sleeve is wrung at the cuff.
	var fore: Transform3D = _global["forearm." + side]
	var turn_ := (fore.basis.inverse() * hand.basis).orthonormalized().get_rotation_quaternion()
	var axis_: Vector3 = l.db
	var twist := Quaternion(axis_.x * axis_.dot(Vector3(turn_.x, turn_.y, turn_.z)), axis_.y * axis_.dot(Vector3(turn_.x, turn_.y, turn_.z)), axis_.z * axis_.dot(Vector3(turn_.x, turn_.y, turn_.z)), turn_.w)
	if twist.length_squared() > 0.01:
		_global["forearm." + side] = Transform3D(fore.basis * Basis(Quaternion.IDENTITY.slerp(twist.normalized(), 0.5)), fore.origin)
	return end + hand.basis * (_grip[side].offset as Vector3)


## Three hanging links, each a damped spring pushed by the motion of the body.
func _swing_cloak(s: Dictionary, chest: Basis, dt: float) -> void:
	var inv := basis.inverse()
	var vel: Vector3 = inv * (s.vel + (s.dodge_dir * 9.0 if s.state == "Dodge" and s.frame < 14.0 else Vector3.ZERO) + (basis.z * 9.0 if s.state == "Charge" else Vector3.ZERO))
	var gust := sin(_time * 1.3) * 0.05 + sin(_time * 3.1 + 1.0) * 0.03
	var lean := chest.get_euler().x
	var steps := ceili(dt * 60.0)
	var step := dt / maxi(1, steps)
	var frame := chest
	for i in 3:
		var k := (i + 1) / 3.0
		var goal := Vector2(clampf(vel.z * 0.10 + vel.y * -0.05, -0.15, 1.25) * (0.75 + 0.25 * k) + 0.05 + gust * k, clampf(vel.x * 0.05, -0.5, 0.5) * k)
		var x: Vector2 = _cloak[i]
		var speed: Vector2 = _cloak_speed[i]
		for n in steps:
			speed += ((goal - x) * (90.0 - 45.0 * k) - speed * (11.0 - 4.0 * k)) * step
			x += speed * step
		# It cannot pass through the back or the legs.
		x.x = maxf(x.x, -0.02)
		_cloak[i] = x
		_cloak_speed[i] = speed
		frame = Basis(Vector3.UP, chest.get_euler().y * (1.0 - 0.6 * k)) * Basis(Vector3.RIGHT, x.x + maxf(0.0, lean) * (0.7 - 0.6 * k)) * Basis(Vector3.BACK, -x.y)
		var bone := "cloak%d" % (i + 1)
		_place(bone, frame, _child(bone, "chest" if i == 0 else "cloak%d" % i))


func _solve(p: Pose, s: Dictionary, dt: float) -> void:
	var feet := _step_feet(p, s, dt)
	var hips_rot := p.hips_rot + Vector3(_flinch.x * 0.2, _flinch.y * 0.2, 0)
	var chest_rot := p.chest_rot + Vector3(_flinch.x, _flinch.y, _flinch.z * 0.6)
	chest_rot.x -= _recoil * 0.3
	# A spine turns so far and no farther; beyond that the hips have to come along.
	hips_rot.y += maxf(0.0, absf(chest_rot.y - hips_rot.y) - 0.75) * signf(chest_rot.y - hips_rot.y)
	hips_rot.x += maxf(0.0, absf(chest_rot.x - hips_rot.x) - 0.65) * signf(chest_rot.x - hips_rot.x) * 0.6
	_ease = 1.0 - exp(-dt * 26.0)
	var hips_at: Vector3 = _rest["hips"] + p.hips

	var hips := _euler(hips_rot)
	# A lunge goes only so deep. A foot still farther away is on its toes and gets pulled along.
	var floor_hips := hips_at.y - 0.13
	for i in 2:
		var side: String = ["L", "R"][i]
		var l: Dictionary = _limbs["thigh." + side]
		var root: Vector3 = Vector3(hips_at.x, floor_hips, hips_at.z) + hips * (_rest["thigh." + side] - _rest["hips"])
		var down: float = root.y - feet[i].y - _rest["foot." + side].y
		var reach: float = (l.a + l.b) * 0.98
		var most := sqrt(maxf(0.01, reach * reach - down * down))
		var away := Vector2(feet[i].x - root.x, feet[i].z - root.z)
		if away.length() > most:
			away = away.normalized() * most
			feet[i] = Vector3(root.x + away.x, feet[i].y, root.z + away.y)
	# Keep the pelvis low enough that neither leg over-stretches.
	for i in 2:
		var side: String = ["L", "R"][i]
		var l: Dictionary = _limbs["thigh." + side]
		var ankle := feet[i] + Vector3(0, _rest["foot." + side].y, 0)
		var root: Vector3 = hips_at + hips * (_rest["thigh." + side] - _rest["hips"])
		var flat := Vector2(root.x - ankle.x, root.z - ankle.z).length()
		var reach: float = (l.a + l.b) * 0.985
		var top := ankle.y + sqrt(maxf(0.04, reach * reach - flat * flat))
		if root.y > top:
			hips_at.y -= root.y - top
	_place("hips", hips, hips_at)
	var chest := _euler(chest_rot)
	_place("spine", hips.slerp(chest, 0.5), _child("spine", "hips"))
	_place("chest", chest, _child("chest", "spine"))
	var gaze := _euler(p.head_rot + Vector3(_flinch.x * 0.7 + chest_rot.x * 0.12, 0, _flinch.z))
	_place("neck", chest.slerp(gaze, 0.5), _child("neck", "chest"))
	_place("head", gaze, _child("head", "neck"))

	for i in 2:
		var side: String = ["L", "R"][i]
		var foot: Foot = _feet[i]
		var yaw := wrapf(foot.yaw - rotation.y, -PI, PI) + (0.12 if side == "L" else -0.75) * (1.0 - clampf(s.vel.length() / 4.0, 0, 1))
		var toe := foot.lifted * 2.2 if p.planted > 0.5 else 0.3 * (1.0 - p.toes)
		if side == "R":
			toe -= 1.35 * p.toes
			yaw *= 1.0 - p.toes
		var frame := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, toe)
		var ankle := feet[i] + Vector3(0, _rest["foot." + side].y + foot.lifted * 0.3, 0)
		var start := _child("thigh." + side, "hips")
		var knee := Basis(Vector3.UP, yaw) * Vector3(0.1 if side == "L" else -0.1, 0.15, 1)
		var end := _limb("thigh." + side, "shin." + side, start, ankle, knee, Basis(Vector3.UP, yaw * 0.6))
		_place("foot." + side, frame, end)
		_place("toe." + side, Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, toe * -0.4), _child("toe." + side, "foot." + side))

	_swing_cloak(s, chest, dt)
	var blade := p.blade.normalized()
	var edge := (p.edge - blade * p.edge.dot(blade)).normalized()
	var grip := p.grip + Vector3(0, 0, -0.16) * _recoil
	# Offset poses are written for an upright body, so follow the pelvis and lean.
	grip += (hips_at - _rest["hips"]) * Vector3(0.6, 0.8, 0.6)
	var shield_at := p.shield + (hips_at - _rest["hips"]) * Vector3(0.6, 0.8, 0.6) + Vector3(0, 0, -0.08) * _recoil
	var frame := Basis(edge.cross(blade) * -1.0, blade, edge)
	var held: Vector3
	if weapon_name == "sword":
		held = _arm("R", grip, blade, Vector3.ZERO, chest)
		if shield and not _shield_gone:
			var face := p.shield_face.normalized()
			var bar := Vector3.UP.cross(face).normalized()
			var plate := Basis(bar, face.cross(bar), face)
			var hold := _arm("L", shield_at, bar * -1.0, face, chest)
			shield.transform = Transform3D(plate, hold + face * 0.012)
		else:
			_arm("L", shield_at + Vector3(0.12, -0.12, -0.1), Vector3(-1, 0.2, 0.2), Vector3(0, 0, 1), chest)
		weapon.transform = Transform3D(frame, held)
	else:
		held = _arm("R", grip + blade * 0.12, blade, Vector3.ZERO, chest) - blade * 0.12
		if p.arm > 0.5:
			_free = 1.0
			_arm("L", shield_at, Vector3(-0.6, 0.6, 0.2), Vector3(0, 0, 1), chest)
		else:
			# The rear hand slides along the haft to where the arm clears the chest, or lets go.
			var spot := held - blade * 0.34
			for slide: float in [0.22, 0.46]:
				var other := held - blade * slide
				if (chest.inverse() * other).x + (chest.inverse() * other).z > (chest.inverse() * spot).x + (chest.inverse() * spot).z + 0.03:
					spot = other
			var local := chest.inverse() * (spot - (_global["chest"] as Transform3D).origin)
			var loose: bool = s.state in ["Hitstun", "Stagger", "Knockdown", "Dead", "Dodge", "Grabbed", "Launched"] or local.x < -0.24 or local.z < 0.02
			_free = move_toward(_free, 1.0 if loose else 0.0, dt * 9.0)
			var rest: Vector3 = (_global["chest"] as Transform3D).origin + chest * Vector3(0.44, -0.22, 0.16)
			_arm("L", spot.lerp(rest, smoothstep(0.0, 1.0, _free)), blade.lerp(chest * Vector3(-0.3, 0.3, 0.9), _free) if _free < 1.0 else chest * Vector3(-0.3, 0.3, 0.9), Vector3.ZERO, chest)
		weapon.transform = Transform3D(frame, held)
	weapon_tip = to_global(weapon.transform * Vector3(0, _tip_length, 0))
	weapon_base = to_global(weapon.transform * Vector3(0, _tip_length * 0.45, 0))

	# Falling and rolling turn the whole body about the hips.
	var root := Transform3D(Basis(Vector3.RIGHT, p.tilt), Vector3.ZERO)
	var pivot := Vector3(0, 0.02, -0.12)
	root.origin = pivot - root.basis * pivot + Vector3(0, p.lift, -0.35 * sin(-p.tilt) + p.slide)
	if s.state == "Jump" and s.jumps == 2 and s.frame < 24.0:
		# The second jump is a tucked flip in the direction of travel.
		var turn := smoothstep(0.0, 1.0, s.frame / 24.0) * TAU
		var way: Vector3 = basis.inverse() * Vector3(s.vel.x, 0, s.vel.z)
		var axis := Vector3.UP.cross(way).normalized() if way.length() > 1.0 else Vector3.RIGHT
		var centre := Vector3(0, 0.95, 0)
		root = Transform3D(Basis(axis, turn), Vector3.ZERO)
		root.origin = centre - root.basis * centre
	if s.move >= 0 and s.pos.y > s.floor + 0.2 and s.state in ["Startup", "Active", "Recovery"]:
		# Air blows roll with the cut, the last one turns over into the slam.
		var slot: String = _duel.move_info(s.move).slot
		var axis := Vector3.ZERO
		if slot == "JL3":
			axis = Vector3.UP
		elif slot == "JH" and s.hover > 0:
			axis = Vector3.RIGHT
		if axis != Vector3.ZERO and s.state == "Startup":
			var middle := Vector3(0, 0.95, 0)
			root = Transform3D(Basis(axis, smoothstep(0.0, 1.0, _u(s, "startup")) * TAU), Vector3.ZERO)
			root.origin = middle - root.basis * middle
	# A throwing spear takes the place of the weapon until it has left the hand.
	var hurling: bool = s.move >= 0 and s.state in ["Startup", "Active", "Recovery"] and _duel.move_info(s.move).slot == "THROW"
	javelin.visible = hurling and s.state == "Startup"
	weapon.visible = not hurling or (s.state == "Recovery" and s.frame > s.recovery * 0.75)
	javelin.transform = weapon.transform
	for item: Node3D in [weapon, shield, javelin]:
		if item:
			item.transform = root * item.transform
	for bone: String in _bones:
		var g: Transform3D = root * _global[bone]
		_global[bone] = g
	for bone: String in _bones:
		var g: Transform3D = _global[bone]
		var parent: int = _parents[bone]
		var local := g
		if parent >= 0:
			local = (_global[skeleton.get_bone_name(parent).replace("_", ".")] as Transform3D).affine_inverse() * g
		skeleton.set_bone_pose_rotation(_bones[bone], local.basis.get_rotation_quaternion())
		skeleton.set_bone_pose_position(_bones[bone], local.origin)
	head_position = to_global(_global["head"].origin + Vector3(0, 0.08, 0))
	chest_position = to_global(_global["chest"].origin + Vector3(0, 0.12, 0))
