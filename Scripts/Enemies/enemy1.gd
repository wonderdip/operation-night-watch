class_name SwarmEnemy
extends CharacterBody3D
## Simple configurable swarm enemy for an arcade FPS (Godot 4, 3D).
##
## Built for "surrounded by a growing horde" gameplay: every enemy rushes the
## player relentlessly, but each one takes a slightly different approach angle
## and speed, and they push away from each other so the swarm spreads out and
## closes in from all sides instead of stacking into one clump.
##
## Setup:
##   1. Scene root = CharacterBody3D, attach this script, save as enemy.tscn.
##   2. Put your player in the "player" group (or change target_group).
##   3. Player can implement take_damage(amount) to receive contact hits.
##   4. Bullets call enemy.take_damage(amount, hit_direction).
##
## Visuals are built in code (glowing geometric shape, Geometry Wars style).
## Turn off build_default_visuals and assign visual_node to use your own model.

signal damaged(amount: float)
signal died(score_value: int)
signal hit_target(target: Node3D, damage: float)

enum Shape { DIAMOND, CUBE, SPHERE, CONE, TORUS }

@export_group("Stats")
@export var max_health: float = 20.0
@export var contact_damage: float = 10.0
@export var contact_range: float = 1.4
@export var contact_height_tolerance: float = 2.0
@export var contact_cooldown: float = 0.8
## Kamikaze mode: the enemy dies when it hits the player.
@export var die_on_contact: bool = false
@export var score_value: int = 10

@export_group("Movement")
@export var move_speed: float = 5.0
## Each enemy rolls its own speed within +/- this fraction, so the swarm staggers.
@export_range(0.0, 1.0) var speed_variance: float = 0.25
@export var acceleration: float = 25.0
## Flying enemies ignore gravity and move in full 3D.
@export var flying: bool = false
@export var fly_height_offset: float = 0.5

@export_group("Swarm")
## Max sideways offset (degrees) from a straight line to the player. Each enemy
## picks a random offset, so they come in from different directions.
@export_range(0.0, 90.0) var flank_angle_degrees: float = 50.0
## Distance over which the flank offset fades out as the enemy closes in.
@export var flank_fade_distance: float = 8.0
## Extra side-to-side weaving (degrees). 0 = none.
@export_range(0.0, 60.0) var weave_degrees: float = 0.0
@export var weave_speed: float = 3.0
@export var separation_radius: float = 1.8
@export var separation_strength: float = 1.5
## How often (seconds) separation is recalculated. Higher = cheaper for big swarms.
@export var separation_interval: float = 0.12

@export_group("Combat Feel")
@export var knockback_strength: float = 6.0
@export var hit_flash_energy: float = 6.0
@export var death_particles: int = 16

@export_group("Look")
@export var build_default_visuals: bool = true
@export var visual_node: Node3D
@export var shape: Shape = Shape.DIAMOND
@export var size: float = 1.0
@export var body_color: Color = Color(0.05, 0.02, 0.08)
@export var glow_color: Color = Color(1.0, 0.1, 0.35)
@export var glow_energy: float = 2.5
@export var spin_degrees_per_second: float = 120.0
@export var bob_amount: float = 0.08
@export var bob_speed: float = 4.0

@export_group("Target")
@export var target_group: StringName = &"player"
## Enemies and the player pass through each other physically (no shoving, no
## depenetration "teleports"). Contact damage is a distance check, not a collision.
@export var ignore_target_collision: bool = true

## Set these before add_child() to scale difficulty (the spawner does this).
var speed_multiplier: float = 1.0
var health_multiplier: float = 1.0

var health: float

var _target: Node3D = null ## the body we chase (position, collision exception)
var _target_root: Node = null ## the node in the target group (receives take_damage)
var _exception_body: PhysicsBody3D = null
var _visual: Node3D = null
var _material: StandardMaterial3D = null
var _flash_tween: Tween = null

var _speed_roll: float = 1.0
var _flank_offset: float = 0.0
var _phase: float = 0.0
var _separation: Vector3 = Vector3.ZERO
var _separation_timer: float = 0.0
var _contact_timer: float = 0.0
var _time: float = 0.0
var _dead: bool = false
var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")


func _ready() -> void:
	add_to_group(&"swarm_enemies")
	health = max_health * health_multiplier

	_speed_roll = 1.0 + randf_range(-speed_variance, speed_variance)
	_flank_offset = deg_to_rad(randf_range(-flank_angle_degrees, flank_angle_degrees))
	_phase = randf() * TAU
	_separation_timer = randf() * separation_interval # stagger updates across the swarm

	_acquire_target()
	_ensure_collision()
	if build_default_visuals:
		_build_visuals()
	elif visual_node:
		_visual = visual_node


func _physics_process(delta: float) -> void:
	if _dead:
		return
	_time += delta

	if not is_instance_valid(_target):
		_acquire_target()

	_separation_timer -= delta
	if _separation_timer <= 0.0:
		_separation_timer = separation_interval
		_update_separation()

	var desired := Vector3.ZERO
	if _target:
		desired = _desired_direction() * move_speed * _speed_roll * speed_multiplier

	if flying:
		velocity = velocity.move_toward(desired, acceleration * delta)
	else:
		var flat := Vector3(velocity.x, 0.0, velocity.z).move_toward(desired, acceleration * delta)
		velocity.x = flat.x
		velocity.z = flat.z
		if is_on_floor():
			velocity.y = 0.0
		else:
			velocity.y -= _gravity * delta

	move_and_slide()

	_contact_timer -= delta
	if _target and _contact_timer <= 0.0:
		_try_contact_hit()

	_animate_visual(delta)


# --- Public API -----------------------------------------------------------

func take_damage(amount: float, hit_direction: Vector3 = Vector3.ZERO) -> void:
	if _dead:
		return
	health -= amount
	damaged.emit(amount)
	_flash()

	if hit_direction != Vector3.ZERO:
		var push := hit_direction.normalized() * knockback_strength
		if not flying:
			push.y = 0.0
		velocity += push

	if health <= 0.0:
		_die()


# --- Target helpers -------------------------------------------------------

func _acquire_target() -> void:
	_release_exception()
	_target = null
	_target_root = get_tree().get_first_node_in_group(target_group)
	if _target_root == null:
		return

	# Prefer the actual physics body. If the group is on a parent node, use its
	# body child so we chase where the player really is, not the parent's origin.
	if _target_root is PhysicsBody3D:
		_target = _target_root as Node3D
	else:
		for child in _target_root.get_children():
			if child is PhysicsBody3D:
				_target = child as Node3D
				break
		if _target == null:
			_target = _target_root as Node3D

	if ignore_target_collision and _target is PhysicsBody3D:
		_exception_body = _target as PhysicsBody3D
		add_collision_exception_with(_exception_body)
		_exception_body.add_collision_exception_with(self)


func _release_exception() -> void:
	if is_instance_valid(_exception_body):
		_exception_body.remove_collision_exception_with(self)
	_exception_body = null


func _exit_tree() -> void:
	_release_exception()


# --- Movement helpers -----------------------------------------------------

func _aim_point() -> Vector3:
	var p := _target.global_position
	if flying:
		p.y += fly_height_offset
	return p


func _desired_direction() -> Vector3:
	var to_target := _aim_point() - global_position
	if not flying:
		to_target.y = 0.0
	var dist := to_target.length()
	if dist < 0.001:
		return Vector3.ZERO

	var dir := to_target / dist

	# Approach angle: full offset far away, fading to a straight line up close.
	var t := clampf((dist - contact_range) / maxf(flank_fade_distance, 0.001), 0.0, 1.0)
	var angle := _flank_offset * t
	if weave_degrees > 0.0:
		angle += sin(_time * weave_speed + _phase) * deg_to_rad(weave_degrees) * t
	dir = dir.rotated(Vector3.UP, angle)

	dir += _separation * separation_strength
	return dir.normalized()


func _update_separation() -> void:
	var push := Vector3.ZERO
	for other in get_tree().get_nodes_in_group(&"swarm_enemies"):
		if other == self:
			continue
		var other_3d := other as Node3D
		if other_3d == null:
			continue
		var offset := global_position - other_3d.global_position
		if not flying:
			offset.y = 0.0
		var d := offset.length()
		if d > 0.001 and d < separation_radius:
			push += offset / d * (1.0 - d / separation_radius)
	_separation = push


func _try_contact_hit() -> void:
	var offset := _target.global_position - global_position
	if absf(offset.y) > contact_height_tolerance:
		return
	offset.y = 0.0
	if offset.length() > contact_range:
		return

	var receiver: Node = _target
	if is_instance_valid(_target_root) and _target_root.has_method("take_damage"):
		receiver = _target_root
	if receiver.has_method("take_damage"):
		receiver.take_damage(contact_damage)
	hit_target.emit(_target, contact_damage)
	_contact_timer = contact_cooldown

	if die_on_contact:
		_die()


# --- Setup helpers --------------------------------------------------------

func _ensure_collision() -> void:
	for child in get_children():
		if child is CollisionShape3D:
			return
	var sphere := SphereShape3D.new()
	sphere.radius = size * 0.5
	var col := CollisionShape3D.new()
	col.shape = sphere
	add_child(col)


func _build_visuals() -> void:
	_visual = Node3D.new()
	add_child(_visual)

	_material = StandardMaterial3D.new()
	_material.albedo_color = body_color
	_material.emission_enabled = true
	_material.emission = glow_color
	_material.emission_energy_multiplier = glow_energy

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = _make_mesh()
	mesh_instance.material_override = _material
	_visual.add_child(mesh_instance)


func _make_mesh() -> Mesh:
	match shape:
		Shape.CUBE:
			var box := BoxMesh.new()
			box.size = Vector3.ONE * size
			return box
		Shape.SPHERE:
			var sphere := SphereMesh.new()
			sphere.radius = size * 0.5
			sphere.height = size
			sphere.radial_segments = 16
			sphere.rings = 8
			return sphere
		Shape.CONE:
			var cone := CylinderMesh.new()
			cone.top_radius = 0.0
			cone.bottom_radius = size * 0.5
			cone.height = size
			cone.radial_segments = 6
			return cone
		Shape.TORUS:
			var torus := TorusMesh.new()
			torus.inner_radius = size * 0.2
			torus.outer_radius = size * 0.5
			return torus
		_: # DIAMOND: a 4-sided, 1-ring sphere is an octahedron
			var diamond := SphereMesh.new()
			diamond.radius = size * 0.5
			diamond.height = size
			diamond.radial_segments = 4
			diamond.rings = 1
			return diamond


# --- Feedback -------------------------------------------------------------

func _animate_visual(delta: float) -> void:
	if _visual == null:
		return
	_visual.rotate_y(deg_to_rad(spin_degrees_per_second) * delta)
	_visual.rotate_x(deg_to_rad(spin_degrees_per_second) * delta)
	if bob_amount > 0.0:
		_visual.position.y = sin(_time * bob_speed + _phase) * bob_amount


func _flash() -> void:
	if _material == null:
		return
	if _flash_tween:
		_flash_tween.kill()
	_material.emission_energy_multiplier = hit_flash_energy
	_flash_tween = create_tween()
	_flash_tween.tween_property(_material, "emission_energy_multiplier", glow_energy, 0.12)


func _die() -> void:
	_dead = true
	
	_release_exception()
	set_deferred("collision_layer", 0)
	set_deferred("collision_mask", 0)
	velocity = Vector3.ZERO
	died.emit(score_value)
	_spawn_burst()
	remove_from_group(&"swarm_enemies")
	var shrink_target: Node3D = _visual if _visual else self
	var tween := create_tween()
	tween.tween_property(shrink_target, "scale", Vector3.ZERO, 0.12)
	tween.tween_callback(queue_free) 

func _spawn_burst() -> void:
	if death_particles <= 0 or get_parent() == null:
		return
	var particles := CPUParticles3D.new()
	particles.one_shot = true
	particles.emitting = false
	particles.amount = death_particles
	particles.lifetime = 0.5
	particles.explosiveness = 1.0
	particles.direction = Vector3.UP
	particles.spread = 180.0
	particles.initial_velocity_min = 3.0
	particles.initial_velocity_max = 7.0
	particles.gravity = Vector3(0.0, -9.8, 0.0)

	var bit := SphereMesh.new()
	bit.radius = 0.06
	bit.height = 0.12
	bit.radial_segments = 6
	bit.rings = 3
	var bit_material := StandardMaterial3D.new()
	bit_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bit_material.albedo_color = glow_color
	bit.material = bit_material
	particles.mesh = bit

	get_parent().add_child(particles)
	particles.global_position = global_position
	particles.emitting = true
	get_tree().create_timer(particles.lifetime + 0.3).timeout.connect(particles.queue_free)
