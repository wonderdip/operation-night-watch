class_name AnimatedCounter
extends Label
## Score counter that counts up one number at a time (90 -> 91 -> 92 ... -> 100)
## instead of jumping, with a small "punch" scale pop whenever score is added.
## Uses a Timer, so nothing runs between ticks. No digit reels needed.

signal value_changed(value: int)
signal finished_counting

@export var spawner: SwarmSpawner

@export var digit_count: int = 6
## Pad with leading zeros up to digit_count (000090). Off = plain number (90).
@export var zero_pad: bool = true
@export var start_value: int = 0

@export_group("Counting")
@export var tick_interval: float = 0.05 ## seconds per tick
## Big jumps take bigger steps so the count finishes in about this long.
## 0 = always +1 per tick, however big the jump.
@export var max_count_time: float = 1.0

@export_group("Look")
@export var font: Font
@export var font_size: int = 24
@export var font_color: Color = Color.WHITE

## Scale pop when score is added. 1.0 or less disables it.
@export var punch_scale: float = 1.25
@export var punch_duration: float = 0.15

var current_value: int = 0

var _target_value: int = 0
var _timer: Timer
var _punch_tween: Tween


func _ready() -> void:
	if font:
		add_theme_font_override("font", font)
	add_theme_font_size_override("font_size", font_size)
	add_theme_color_override("font_color", font_color)

	_timer = Timer.new()
	_timer.timeout.connect(_on_tick)
	add_child(_timer)
	
	_show_value(start_value)
	_target_value = current_value
	
	if spawner:
		spawner.enemy_spawned.connect(_on_enemy_spawned)


# --- Public API -----------------------------------------------------------

func add_score(amount: int) -> void:
	# Add to the target, not current_value, so rapid kills stack correctly.
	_target_value = clampi(_target_value + amount, 0, _max_value())
	_start_counting()
	_punch()


func set_value(new_value: int, animate: bool = true) -> void:
	_target_value = clampi(new_value, 0, _max_value())
	if animate:
		_start_counting()
	else:
		_timer.stop()
		_show_value(_target_value)


# --- Counting -------------------------------------------------------------

func _start_counting() -> void:
	if _timer.is_stopped() and current_value != _target_value:
		_timer.start(tick_interval)


func _on_tick() -> void:
	var remaining: int = _target_value - current_value
	if remaining == 0:
		_timer.stop()
		return

	# Normally +1 per tick. For big jumps, take bigger steps so the count
	# still finishes within max_count_time.
	var step: int = 1
	if max_count_time > 0.0:
		var max_ticks: int = maxi(1, int(max_count_time / tick_interval))
		step = maxi(1, ceili(float(absi(remaining)) / max_ticks))
	step = mini(step, absi(remaining))

	_show_value(current_value + step * signi(remaining))

	if current_value == _target_value:
		_timer.stop()
		finished_counting.emit()


func _show_value(value: int) -> void:
	current_value = clampi(value, 0, _max_value())
	var digits: String = str(current_value)
	text = digits.pad_zeros(digit_count) if zero_pad else digits
	value_changed.emit(current_value)


func _max_value() -> int:
	return int(pow(10, digit_count)) - 1


# --- Feedback -------------------------------------------------------------

func _punch() -> void:
	if punch_scale <= 1.0:
		return
	if _punch_tween:
		_punch_tween.kill()
	pivot_offset = size / 2.0
	scale = Vector2.ONE * punch_scale
	_punch_tween = create_tween()
	_punch_tween.tween_property(self, "scale", Vector2.ONE, punch_duration) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


# --- Spawner hookup -------------------------------------------------------

func _on_enemy_spawned(enemy: Node3D) -> void:
	var swarm := enemy as SwarmEnemy
	if swarm:
		swarm.died.connect(add_score)
