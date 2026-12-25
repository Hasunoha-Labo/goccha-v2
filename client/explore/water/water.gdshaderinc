// What everything about the water shares: where the shore lies, how the water runs, how much of it
// the traveller sees, and streaks carried along by the current. Everything is taken at texels of
// 1/32 m, the grid the ground's own pictures are drawn on. crates/water makes the pictures.

/// Distance to the shore [m], positive in water.
uniform sampler2D shore : filter_linear, repeat_disable;
/// Along the stream, across it, and how fast it runs east and south [m/s].
uniform sampler2D run : filter_linear, repeat_disable;
/// 1 where the traveller sees the tile now.
uniform sampler2D sight : filter_linear, repeat_disable;
/// Distance to the nearest stepping stone the traveller knows [m], where there is any.
uniform sampler2D stones : filter_linear, repeat_disable;
uniform bool stony = false;
/// The tiles these pictures cover.
uniform vec2 corner;
uniform vec2 side = vec2(34.0);
/// The water's own clock [s].
uniform float now = 0.0;
/// Light of the sky (daylight.gd), linear, and how much of the sun is there.
uniform vec3 sky_low = vec3(0.19, 0.26, 0.37);
uniform vec3 sky_high = vec3(0.36, 0.46, 0.55);
uniform float day = 1.0;
/// How low the sun stands: its light no longer reaches down between the banks, the sky's does.
uniform float low_sun = 0.0;

vec3 lin(float r, float g, float b) {
	return pow(vec3(r, g, b) / 255.0, vec3(2.2));
}

vec2 texel(vec2 at) {
	return (floor(at * 32.0) + 0.5) / 32.0;
}

float hash(ivec2 p) {
	uint h = uint(p.x) * 374761393u + uint(p.y) * 668265263u;
	h = (h ^ (h >> 13u)) * 1274126177u;
	return float((h ^ (h >> 16u)) & 65535u) / 65535.0;
}

float cloud(vec2 p) {
	vec2 f = floor(p);
	vec2 u = p - f;
	u = u * u * (3.0 - 2.0 * u);
	ivec2 i = ivec2(f);
	return mix(mix(hash(i), hash(i + ivec2(1, 0)), u.x), mix(hash(i + ivec2(0, 1)), hash(i + ivec2(1, 1)), u.x), u.y);
}

float shore_at(vec2 at) {
	return texture(shore, (at - corner) / side).r;
}

/// How much the water at `at` moves (x) and how much it stands still (y). What the traveller does
/// not see now stands still, whatever hour or season it was seen in. It is not dimmed as what is
/// only remembered on the land is (land_view.gd): the ground around it is not dimmed either, and
/// the water would lie in it as a dark band. Between the two both are nought, so that nothing is
/// seen to jump where one passes into the other.
vec2 seen(vec2 at) {
	float share = texture(sight, (at - corner) / side).r;
	return vec2(smoothstep(0.5, 1.0, share), 1.0 - smoothstep(0.0, 0.5, share));
}

/// The clock for water that moves by `live`: it stands where nobody looks.
float clock(vec2 live) {
	return live.x > 0.0 ? now : 0.0;
}

float threads(vec2 way, vec2 size) {
	return 0.62 * cloud(way * size) + 0.38 * cloud(way * size * vec2(2.3, 1.9) + 31.7);
}

/// Where the stream widens and slows, its own measure widens with it, and in the narrows it
/// shrinks. Finer or coarser threads take over there, so a streak is about as long and as thin
/// everywhere.
float even_threads(vec2 way, vec2 size, float speed) {
	float finer = clamp(log2(0.75 / max(speed, 0.05)), -2.0, 3.99);
	float whole = floor(finer);
	float over = smoothstep(0.3, 0.7, finer - whole);
	float one = over < 1.0 ? threads(way, size * exp2(whole)) : 0.0;
	return over > 0.0 ? mix(one, threads(way + 11.3, size * exp2(whole + 1.0)), over) : one;
}

/// Streaks drawn out along the current. Each half of the picture is carried on for a while at the
/// water's own speed and then taken up again behind, while the other half shows, so nothing is
/// stretched for long. `size` is how fine they are along and across the stream.
float streaks(vec4 stream, vec2 size, float time) {
	float speed = length(stream.zw);
	float carried = speed * speed;
	const float TURN = 2.6;
	float phase = time / TURN + 0.35 * cloud(stream.xy * 0.7);
	float a = fract(phase);
	float b = fract(phase + 0.5);
	float ia = floor(phase) * 7.13;
	float ib = floor(phase + 0.5) * 7.13 + 3.9;
	float one = even_threads(vec2(stream.x - carried * (a - 0.5) * TURN, stream.y + ia), size, speed);
	float two = even_threads(vec2(stream.x - carried * (b - 0.5) * TURN, stream.y + ib), size, speed);
	return mix(one, two, abs(a * 2.0 - 1.0));
}

/// The colour of something `under` metres below the water's face, seen from `to_eye`: what is left
/// of its own after the way down and back, and the light that hangs in the water. `shine` is what
/// of it the sky gives where no sun reaches.
vec3 sunk(vec3 tone, float under, vec3 to_eye, out vec3 shine) {
	float slant = 1.0 / sqrt(1.0 - (1.0 - to_eye.y * to_eye.y) / 1.77);
	float way = under * (0.7 + 0.6 * slant);
	vec3 left = exp(-vec3(1.05, 0.25, 0.29) * way);
	vec3 hanging = mix(vec3(0.06, 0.40, 0.60), vec3(0.055, 0.275, 0.335), day) * (1.0 - left.r);
	vec3 seen_tone = tone * left + hanging;
	shine = (hanging + seen_tone * 0.35) * sky_high * (0.55 + 0.9 * low_sun);
	return seen_tone;
}
