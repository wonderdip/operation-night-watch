class_name SwarmSpawner
extends Node3D
## Spawns SwarmEnemy scenes in a ring around the player and ramps up the
## pressure over time: faster spawns, bigger bursts, faster and tougher enemies.
## Each burst is spread evenly around the circle so the player gets surrounded.

signal enemy_spawned(enemy: Node3D)

@export var enemy_scene: PackedScene
@export var target_group: StringName = &"player"
@export var auto_start: bool = true

@export_group("Spawn Area")
@export var spawn_radius_min: float = 18.0
@export var spawn_radius_max: float = 28.0
## Height above the player's position. Roughly half the enemy's size for ground enemies.
@export var spawn_height: float = 0.6

@export_group("Pacing")
@export var start_interval: float = 1.2
@export var min_interval: float = 0.25
## Seconds shaved off the spawn interval for every second that passes.
@export var interval_shrink_per_second: float = 0.01
@export var spawns_per_tick_start: int = 1
@export var spawns_per_tick_max: int = 4
@export var seconds_per_extra_spawn: float = 30.0
@export var max_alive: int = 120

@export_group("Escalation")
## 0.1 = +10% per minute.
@export var speed_growth_per_minute: float = 0.1
@export var health_growth_per_minute: float = 0.1
@export var max_speed_multiplier: float = 2.0
@export var max_health_multiplier: float = 3.0

var running: bool = false

var _elapsed: float = 0.0
var _timer: float = 0.0
var _target: Node3D = null


func _ready() -> void:
	running = auto_start


func start() -> void:
	running = true


func stop() -> void:
	running = false


func reset() -> void:
	_elapsed = 0.0
	_timer = 0.0


func _process(delta: float) -> void:
	if not running or enemy_scene == null:
		return

	_elapsed += delta
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = maxf(min_interval, start_interval - interval_shrink_per_second * _elapsed)

	if not is_instance_valid(_target):
		_target = get_tree().get_first_node_in_group(target_group) as Node3D
		if _target == null:
			return

	var count := mini(spawns_per_tick_start + int(_elapsed / maxf(seconds_per_extra_spawn, 0.001)), spawns_per_tick_max)
	var base_angle := randf() * TAU
	for i in count:
		if get_tree().get_nodes_in_group(&"swarm_enemies").size() >= max_alive:
			return
		_spawn_one(base_angle + TAU * float(i) / float(count))


func _spawn_one(angle: float) -> void:
	var enemy := enemy_scene.instantiate() as Node3D
	if enemy == null:
		return

	var minutes := _elapsed / 60.0
	if enemy is SwarmEnemy:
		enemy.speed_multiplier = minf(1.0 + speed_growth_per_minute * minutes, max_speed_multiplier)
		enemy.health_multiplier = minf(1.0 + health_growth_per_minute * minutes, max_health_multiplier)

	add_child(enemy)
	var radius := randf_range(spawn_radius_min, spawn_radius_max)
	enemy.global_position = _target.global_position \
			+ Vector3(cos(angle), 0.0, sin(angle)) * radius \
			+ Vector3.UP * spawn_height
	enemy_spawned.emit(enemy)
