extends RefCounted
## Ported from goccha ba6af630 src/view/encumbrance_view.gd, trimmed to the tier styles and the
## caution ratio. The styles are unchanged except the preload path; the ratio comes from the
## rule the world publishes with the character's own vitals. The weight's wording is v2's own,
## shared by the HUD and the bag.
## 荷重の段階（normal / overburdened / overloaded）を画面の配色と文言にする。表示専用。
## 閾値は世界が vitals で公開する値だけを使い、ここでは色と目印の位置だけを決める。

const UiStyle := preload("res://explore/ui/ui_style.gd")
const SelfVitals := preload("res://explore/ui/self_vitals.gd")
## VoxelGauge.threshold_ratio の「目印を引かない」値。
const NO_CAUTION := -1.0

## 段階ごとの配色。gauge はボクセルゲージの上・中・下段、rim はその枠、text は重さの数値、
## pill_* は HUD の札、badge_* は鞄の警告札、stat は罰を受ける数値（DV）、bar は平らなゲージ。
const STYLES := {
	"normal":
	{
		"hue": "緑",
		"gauge": [Color("76d880"), Color("49a854"), Color("2b6c36")],
		"rim": Color("594030"),
		"text": Color("b8e8bc"),
		"pill_tag": "荷",
		"pill_bg": Color("213b25"),
		"pill_fg": Color("9ae29e"),
		"badge_bg": Color("213b25"),
		"badge_rim": Color("49a854"),
		"badge_fg": Color("b8e8bc"),
		"stat": UiStyle.WHEAT,
		"bar": UiStyle.LEAF,
	},
	"overburdened":
	{
		"hue": "黄",
		"gauge": [Color("fae068"), Color("d8a028"), Color("906414")],
		"rim": Color("c8962c"),
		"text": Color("ffe066"),
		"pill_tag": "超過",
		"pill_bg": Color("3b2d12"),
		"pill_fg": Color("ffe066"),
		"badge_bg": Color("3b2d12"),
		"badge_rim": Color("e6b432"),
		"badge_fg": Color("ffe278"),
		"stat": UiStyle.HARVEST,
		"bar": UiStyle.HARVEST,
	},
	"overloaded":
	{
		"hue": "赤",
		"gauge": [Color("f4665c"), Color("c8342c"), Color("821c18")],
		"rim": Color("ee584e"),
		"text": Color("ff8e86"),
		"pill_tag": "過積載",
		"pill_bg": Color("4a1816"),
		"pill_fg": Color("ff8e86"),
		"badge_bg": Color("421715"),
		"badge_rim": Color("ee584e"),
		"badge_fg": Color("ffaaa2"),
		"stat": UiStyle.ROSE,
		"bar": UiStyle.CRIMSON,
	},
}
const FALLBACK := "normal"


## tier_id（get_player_derived_stats の encumbrance）の配色。知らない段階は通常の配色。
static func style(tier_id: String) -> Dictionary:
	return STYLES.get(tier_id, STYLES[FALLBACK])


## 荷重が「超過」の段階に入る積載の割合。食事の要らない体でも同じ段階の境目を指すので、
## 満腹度が減るとは限らない。VoxelGauge.threshold_ratio にそのまま渡す。
## 自分の状態が公開されていないとき（null）と、上限以上で始まる規則では目印を引かない。
static func caution_ratio(needs: SelfVitals.Needs) -> float:
	if needs == null or needs.burden_threshold_permille >= 1000:
		return NO_CAUTION
	return needs.burden_threshold_permille / 1000.0


## 重さの書き方。1000 g を 1s とし、1s 以上は小数 1 桁、1s 未満は小数 2 桁まで（余る 0 は出さない）。
## 1s に届かない重さを 1.0s と、0 でない重さを 0.0s と書かない。表示だけに使い、段階や目印を
## この丸めた値から求めない。
static func grams(weight_g: int) -> String:
	if weight_g >= 1000:
		return "%.1fs" % (weight_g / 1000.0)
	var hundredths := clampi(roundi(weight_g / 10.0), mini(weight_g, 1), 99)
	return ("%.2f" % (hundredths / 100.0)).trim_suffix("0") + "s"
