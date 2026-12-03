extends Node3D

@export var animation_player: AnimationPlayer
@export var bullet: PackedScene

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	pass # Replace with function body.


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	pass


func _input(event: InputEvent) -> void:
	if Input.is_action_just_pressed("shoot"):
		shoot()

func shoot():
	if animation_player:
		animation_player.play("Shot")
		var bullet_instance : Bullet = bullet.instantiate()
		get_tree().current_scene.add_child(bullet_instance, true)
