extends RefCounted
## Ported from v1 src/view/voxel_face_motion.gd @ ba6af630.
## リグの差し替えをまたぐ表情の現在値。時刻は姿勢を評価した回数ではなく生活層の時計を使う。

const Details := preload("res://actor/face_details.gd")
const ANGRY_LIDS := 0.40
const TIRED_LIDS := 0.50

# 瞼の閉じ具合、怒り眉、困り眉、笑い目の高さ。
const EYES := {
	"focused": Vector4(0.60, 1, 0, 0),
	"angry": Vector4(ANGRY_LIDS, 1, 0, 0),
	"fear": Vector4(0, 0, 1, 0),
	"smile": Vector4(1, 0, 0, 0.55),
	"happy": Vector4(1, 0, 0, 1),
	"tired": Vector4(TIRED_LIDS, 0, 0, 0),
	"sleep": Vector4(1, 0, 0, 0),
	"pain": Vector4(1, 0, 0, 0),
	"relieved": Vector4(1, 0, 0, 0),
	"proud": Vector4(0.32, 0, 0, 0),
	"annoyed": Vector4(0.50, 0, 0, 0),
	"sad": Vector4(0.42, 0, 1, 0),
	"sinister": Vector4(0.52, 1, 0, 0),
	"shy": Vector4(0.25, 0, 0, 0),
	"ko": Vector4(1, 0, 0, 0),
}

# 幅、高さ、口角の上下、左右差。単位は顔のボクセル。
const MOUTHS := {
	"smile": Vector4(1.32, 0.36, 0.26, 0),
	"happy": Vector4(1.65, 0.65, 0.36, 0),
	"surprised": Vector4(1.13, 1.27, 0, 0),
	"pain": Vector4(1.45, 0.48, -0.27, 0),
	"fear": Vector4(0.95, 0.74, -0.10, 0),
	"proud": Vector4(1.25, 0.36, 0.14, 0.14),
	"confused": Vector4(1.0, 0.34, 0.0, -0.14),
	"sad": Vector4(1.12, 0.36, -0.23, 0),
	"relieved": Vector4(1.20, 0.32, 0.20, 0),
	"curious": Vector4(0.68, 0.58, 0, 0),
	"sinister": Vector4(1.62, 0.42, 0.28, 0.12),
	"shy": Vector4(0.90, 0.30, 0.16, 0),
}

var pitch := 0.0
var eyes := Vector4.ZERO
var mouth := Vector4.ZERO
var detail := ""
var weight := 0.0
## VoxelBlinkClock のまばたきの閉じ具合 0..1（生活層が毎フレーム入れる）。
var blink := 0.0
var _target := "neutral"
var _time := 0.0
var _elapsed := 0.0
var _duration := 0.0
var _from_pitch := 0.0
var _to_pitch := 0.0
var _from_eyes := Vector4.ZERO
var _from_mouth := Vector4.ZERO
var _from_detail := ""
var _from_weight := 0.0
var _to_eyes := Vector4.ZERO
var _to_mouth := Vector4.ZERO
var _to_detail := ""


func update(
	expr: String, has_smile: bool, time: float, talking: bool, attacking: bool, snap: bool
) -> void:
	var delta := maxf(0.0, time - _time)
	_time = time
	if expr != _target:
		_from_pitch = pitch
		_to_pitch = 0.0
		if not attacking and not talking:
			if expr == "smile":
				_to_pitch = deg_to_rad(3.0)
			elif expr == "surprised":
				_to_pitch = deg_to_rad(-4.5)
		_from_eyes = eyes
		_from_mouth = mouth
		_from_detail = detail
		_from_weight = weight
		_to_eyes = EYES.get(expr, Vector4.ZERO)
		if not has_smile and expr in ["smile", "happy"]:
			_to_eyes = Vector4(0.30 if expr == "smile" else 0.48, 0, 0, 0)
		_to_mouth = MOUTHS.get(expr, Vector4.ZERO)
		_to_detail = expr if expr in Details.DETAILS else ""
		_duration = _seconds(expr, talking, attacking)
		_elapsed = 0.0
		_target = expr
	if _elapsed >= _duration:
		return
	_elapsed = _duration if snap else minf(_duration, _elapsed + delta)
	if _elapsed >= _duration:
		pitch = _to_pitch
		eyes = _to_eyes
		mouth = _to_mouth
		detail = _to_detail
		weight = 0.0 if detail.is_empty() else 1.0
		return
	var t := _elapsed / _duration
	pitch = lerpf(_from_pitch, _to_pitch, smoothstep(0.0, 1.0, t))
	var closing := _to_eyes.x > _from_eyes.x
	var lids := smoothstep(0.0, 0.64, t) if closing else smoothstep(0.22, 1.0, t)
	eyes = _from_eyes.lerp(_to_eyes, smoothstep(0.0, 1.0, t))
	eyes.x = lerpf(_from_eyes.x, _to_eyes.x, lids)
	if expr == "surprised":
		var flutter := smoothstep(0.0, 0.32, t) * (1.0 - smoothstep(0.32, 0.68, t))
		eyes.x = maxf(eyes.x, flutter)
	# 眉が目の高さまで縮む間は、次の眉や閉じた目の線を重ねない。
	for axis: int in [1, 2]:
		if _to_eyes[axis] == 0.0:
			eyes[axis] = _from_eyes[axis] * (1.0 - smoothstep(0.0, 0.40, t))
		elif (
			_from_eyes[axis] == 0.0
			and (_from_eyes.w > 0.0 or _from_eyes[3 - axis] > 0.0 or not _from_detail.is_empty())
		):
			eyes[axis] = _to_eyes[axis] * smoothstep(0.42, 1.0, t)
	# 笑い目は瞼が下りてから描き、目を開ける前にしまう。
	if _from_eyes.w == 0.0 or _to_eyes.w == 0.0:
		eyes.w = lerpf(
			_from_eyes.w,
			_to_eyes.w,
			smoothstep(0.48, 1.0, t) if _to_eyes.w > 0.0 else smoothstep(0.0, 0.36, t)
		)
	var start := 0.32 if _from_mouth == Vector4.ZERO else 0.0
	var end := 0.65 if _to_mouth == Vector4.ZERO else 1.0
	mouth = _from_mouth.lerp(_to_mouth, smoothstep(start, end, t))
	_blend_detail(t)


func _blend_detail(t: float) -> void:
	if _from_detail == _to_detail:
		detail = _to_detail
		weight = 0.0 if detail.is_empty() else lerpf(_from_weight, 1.0, smoothstep(0.0, 1.0, t))
	elif not _from_detail.is_empty() and t < 0.42:
		detail = _from_detail
		weight = _from_weight * (1.0 - smoothstep(0.0, 0.42, t))
	else:
		detail = _to_detail
		var had_brow := _from_eyes.y > 0.0 or _from_eyes.z > 0.0
		var start := 0.0 if _from_detail.is_empty() and not had_brow else 0.42
		if detail in ["pain", "relieved"]:
			start = 0.46
		weight = 0.0 if detail.is_empty() else smoothstep(start, 1.0, t)


static func _seconds(expr: String, talking: bool, attacking: bool) -> float:
	match expr:
		"pain":
			return 0.075
		"surprised", "fear", "alert":
			return 0.12
		"angry", "focused", "earnest":
			return 0.10 if attacking else 0.16
		"smile", "happy":
			return 0.22 if talking else 0.28
		"relieved", "sleep", "tired", "sad":
			return 0.34
		_:
			return 0.30 if expr == "neutral" else 0.20
