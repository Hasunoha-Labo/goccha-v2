extends RefCounted
## Ported from v1 src/view/voxel_blink_clock.gd @ ba6af630.
## アクター 1 体のまばたきの予定と瞼の閉じ具合。クリップにまばたきを焼き込むとループの周期で
## 必ず同じ所で瞬き、つなぎ目が見えるので、まばたきは実時間のこの時計だけが出す。
##
## 間隔はアクター id と回数だけから決まり（INTERVAL_MIN〜INTERVAL_MAX 秒）、隣り合う個体は揃わない。
## DOUBLE_CHANCE の割合で DOUBLE_GAP 後にもう 1 回瞬く。止められている間（警戒・逃走・驚きなど）に
## 時刻が来たまばたきは、止めが解けてから CATCH_UP 秒後に瞬く（見開いた後に目を休める）。
## 止められた瞬間に途中のまばたきは打ち切り、瞼は表情の値へ戻る。
##
## 瞼は CLOSE_SEC で閉じ、SHUT_SEC 閉じたまま、OPEN_SEC で開く。フレームの刻みが粗くても、
## 始めたまばたきは閉じきった姿を必ず 1 フレームは出す。ただし 1 フレームの間に予定の時刻を DURATION
## 以上過ぎた（処理落ち・おおむね 5 fps 未満）まばたきは、出さずに次の予定へ送る。

const INTERVAL_MIN := 2.2
const INTERVAL_MAX := 6.0
const DOUBLE_CHANCE := 0.15
const DOUBLE_GAP := 0.32
const CATCH_UP := Vector2(0.12, 0.35)
const CLOSE_SEC := 0.06
const SHUT_SEC := 0.03
const OPEN_SEC := 0.11
const DURATION := CLOSE_SEC + SHUT_SEC + OPEN_SEC
## 間隔・二度瞬き・追いつきを散らす無理数（黄金比の共役、プラスチック数の逆数、√2 - 1）。
const ID_SPREAD := 0.6180339887
const COUNT_SPREAD := 0.7548776662
const DOUBLE_SPREAD := 0.4142135624

var _entity_id: int
var _count := 0
var _wait: float
var _age := -1.0
var _shown_shut := false
var _due := false


## 最初のまばたきは 0〜INTERVAL_MAX 秒に散らし、一斉に現れた群れが揃って瞬かないようにする。
func _init(entity_id: int) -> void:
	_entity_id = entity_id
	_wait = INTERVAL_MAX * _frac(entity_id, 0, ID_SPREAD)


## entity_id の count 回目のまばたきから次までの間隔 [秒]。id と count だけから決まる。
static func interval(entity_id: int, count: int) -> float:
	if _frac(entity_id, count, DOUBLE_SPREAD) < DOUBLE_CHANCE:
		return DOUBLE_GAP
	return lerpf(INTERVAL_MIN, INTERVAL_MAX, _frac(entity_id, count, ID_SPREAD))


## 瞬き始めてから age 秒の瞼の閉じ具合 0..1。
static func closure_at(age: float) -> float:
	if age < 0.0 or age >= DURATION:
		return 0.0
	if age < CLOSE_SEC:
		return smoothstep(0.0, CLOSE_SEC, age)
	if age < CLOSE_SEC + SHUT_SEC:
		return 1.0
	return 1.0 - smoothstep(0.0, OPEN_SEC, age - CLOSE_SEC - SHUT_SEC)


static func _frac(entity_id: int, count: int, spread: float) -> float:
	return fposmod(float(entity_id) * spread + float(count) * COUNT_SPREAD, 1.0)


## 時計を delta 秒進め、今の瞼の閉じ具合 0..1 を返す。allowed が偽（まばたきを止めている）なら 0。
func advance(delta: float, allowed: bool) -> float:
	if not allowed:
		_age = -1.0
		_wait -= delta
		if _wait <= 0.0:
			_due = true
			_wait = 0.0
		return 0.0
	if _due:
		_due = false
		_wait = lerpf(CATCH_UP.x, CATCH_UP.y, _frac(_entity_id, _count, DOUBLE_SPREAD))
	_wait -= delta
	if _age >= 0.0:
		_age += delta
		if _age >= DURATION:
			if not _shown_shut:
				_shown_shut = true
				_age = CLOSE_SEC + SHUT_SEC
				return 1.0
			_age = -1.0
	if _age < 0.0 and _wait <= -DURATION:
		# 1 フレームでまばたき 1 回分を飛び越した（処理落ち）。揃って閉じた絵を出さずに次へ送る。
		_wait = interval(_entity_id, _count)
		_count += 1
	if _age < 0.0 and _wait <= 0.0:
		_age = -_wait
		_shown_shut = false
		_wait += interval(_entity_id, _count)
		_count += 1
	if _age < 0.0:
		return 0.0
	if _age >= CLOSE_SEC and not _shown_shut:
		_shown_shut = true
		return 1.0
	return closure_at(_age)
