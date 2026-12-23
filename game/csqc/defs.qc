/*
	Client game code settings. The client only ever runs in RAVAGE's own
	engine, so it may use FTE's extended instruction set (doubles, for
	precise timing).
*/

#pragma target fte

// Whether you are watching others play, as a spectator or in a match demo
// (an MVD). Fire switches between following a player and flying freely,
// and while following, jump moves on to the next player.
float() Watching =
{
	return isdemo() == 2 || getplayerkeyfloat(player_localnum, "*spectator");
};

// The player whose view and HUD are shown: yourself, or while watching,
// the player the view follows. The engine may still name one who has left.
float() PlayerWatched =
{
	if (Watching() && player_localentnum > 0 && getplayerkeyvalue(player_localentnum - 1, "name") != "")
		return player_localentnum - 1;
	return player_localnum;
};

// Whether there is such a player. In free flight the view is your own, and
// there is no HUD or weapon to show.
float() PlayerShown =
{
	return !Watching() || PlayerWatched() != player_localnum;
};

// A stat of that player. The server sends a spectator the stats of whoever
// they follow; a match demo has every player's stats.
float(float stat) PlayerStat =
{
	local float p;

	if (isdemo() != 2)
		return getstatf(stat);
	p = PlayerWatched();
	// The match state is the same for everyone, so in free flight any
	// player's will do.
	if (!PlayerShown() && stat >= STAT_RV_MATCH_STATE)
		for (p = 0; p < 31 && (getplayerkeyvalue(p, "name") == "" || getplayerkeyfloat(p, "*spectator")); p = p + 1)
			;
	return getplayerstat(p, stat, EV_FLOAT);
};

// Defined after hud.qc, which uses them.
float ms_players;
float() MatchStats_WonByForfeit;
void(vector pos) Hud_MatchStats;
