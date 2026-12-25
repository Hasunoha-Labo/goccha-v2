extends RefCounted
## A trial for whoever shows creatures (#140), not part of the game: where a motion that strikes is, so many ticks after it began, when the rules
## have said at which tick it strikes. The list says when it does in the file (``strikes``) and when it lets go for that (``lets_go``). The strike itself is
## always as quick as it was drawn, and all the time before it goes into drawing back: so a slow one is a longer threat and not a slow motion, and nothing
## stands still before it strikes. A motion that never lets go is quicker or slower as a whole up to where it strikes.
## It takes the ticks from the rules and asks nothing of the body or its kind.

const TICKS := 64.0


## Where in the motion it is [s]. ``motion`` is the list's row of it, ``since`` the ticks since it began, and it strikes at ``ticks`` exactly.
static func at(motion: Dictionary, since: float, ticks: int) -> float:
	var strikes := float(motion.strikes)
	if since >= ticks:
		return minf(float(motion.seconds), strikes + (since - ticks) / TICKS)
	var lets_go := float(motion.get("lets_go", strikes))
	# When it does, for the strike to be in time.
	var goes := ticks / TICKS - (strikes - lets_go)
	var now := since / TICKS
	return now * lets_go / goes if now < goes else lets_go + now - goes
