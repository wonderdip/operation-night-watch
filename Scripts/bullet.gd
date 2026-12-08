extends Area3D
class_name Bullet

var direction: Vector3
var max_dist: float = 100.0
var distance_traveled: float = 0.0
var speed: float = 50.0

func _ready() -> void:
	var player = get_tree().get_first_node_in_group("player")
	var head = player.BULLET_SPAWN

	global_position = head.global_position
	direction = -head.global_transform.basis.z.normalized()

func _physics_process(delta: float) -> void:
	var movement = direction * speed * delta

	global_position += movement
	distance_traveled += movement.length()

	if distance_traveled >= max_dist:
		queue_free()

func _on_body_entered(body: Node3D) -> void:
	if body is SwarmEnemy:
		body.take_damage(10, global_position)
		queue_free()
		
		
