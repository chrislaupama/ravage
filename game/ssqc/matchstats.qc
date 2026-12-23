/*
	Match recording and post-match statistics.

	Every match is recorded on the server as an MVD demo, from the moment
	it starts until a few seconds into the scoreboard, in demos/ in the
	game folder. Watch one with "playdemo demos/<name>.mvd". The demo
	carries a copy of the client game code, so it still plays after the
	game changes.

	While a match is on, each player's statistics are counted from server
	events: shots and hits by weapon, damage dealt and taken, frags,
	deaths and pickups. When it ends they go to every client for the
	scoreboard (EV_MATCH_STATS in game/shared/stats.qc) and to
	data/matches/<name>.json in the game folder, named after the demo.

	A shot is one trigger pull: a shotgun blast or a rocket counts as one,
	and hits if any of it damages the opponent. Each lightning gun tick is
	a shot. Self damage counts as damage taken but not dealt.
*/

.float rv_stat[MS_COUNT];
.float rv_in_match;			// on a player: they are playing the match, so it counts them
.float rv_weapon;			// on a projectile: the WEP_ that fired it
.float rv_hit;				// on a projectile: it has already counted a hit
float stats_firing;			// WEP_ being fired right now, for hitscan hits
float stats_fire_hit;		// that shot hit the opponent
float stats_recording;		// a demo is being recorded
var float autocvar_rv_record = 1;	// 0 turns match recording off
string stats_name;			// the match's demo and stats file name

float() MatchStats_Counting =
{
	return rv_match_state == MATCH_PLAYING || rv_match_state == MATCH_OVERTIME;
};

void(entity e) MatchStats_Reset =
{
	local float i;

	for (i = 0; i < MS_COUNT; i = i + 1)
		e.rv_stat[i] = 0;
};

// From ClientConnect. A Duel is between the players who started it: whoever
// takes the place of one who left waits for the next. Without warmup anyone
// can join in.
void(entity p) MatchStats_Join =
{
	MatchStats_Reset(p);
	p.rv_in_match = (MatchStats_Counting() && !autocvar_rv_warmup);
};

// From ClientDisconnect. The engine is about to reuse or clear the player's
// entity, so a "leaver" entity keeps their statistics for the end of the
// match. Without warmup that is no forfeit: the match just goes on.
void(entity p) MatchStats_Leave =
{
	local entity leaver;
	local float i;

	if (!p.rv_in_match || !MatchStats_Counting())
		return;
	p.rv_in_match = FALSE;
	leaver = spawn();
	leaver.classname = "leaver";
	leaver.owner = p;
	leaver.netname = strzone(p.netname);
	for (i = 0; i < MS_COUNT; i = i + 1)
		leaver.rv_stat[i] = p.rv_stat[i];
	leaver.rv_stat[MS_FORFEIT] = autocvar_rv_warmup != 0;
};

// Steps through everyone who played the match, from world back to world:
// the players still here, then those who left.
entity(entity p) MatchStats_Next =
{
	if (p.classname != "leaver")
	{
		while ((p = find(p, classname, "player")))
			if (p.rv_in_match)
				return p;
	}
	return find(p, classname, "leaver");
};

// Before and after the weapon code fires a shot.
void(float wep) MatchStats_FireStart =
{
	stats_firing = wep;
	stats_fire_hit = FALSE;
};

void() MatchStats_FireEnd =
{
	if (stats_firing && MatchStats_Counting())
	{
		self.rv_stat[MS_SHOTS + stats_firing - 1] = self.rv_stat[MS_SHOTS + stats_firing - 1] + 1;
		if (stats_fire_hit)
			self.rv_stat[MS_HITS + stats_firing - 1] = self.rv_stat[MS_HITS + stats_firing - 1] + 1;
	}
	stats_firing = 0;
};

// From T_Damage, with the health and armor the hit actually took.
void(entity targ, entity inflictor, entity attacker, float damage) MatchStats_Damage =
{
	if (!MatchStats_Counting() || targ.classname != "player")
		return;
	targ.rv_stat[MS_DAMAGE_TAKEN] = targ.rv_stat[MS_DAMAGE_TAKEN] + damage;
	if (attacker == targ || attacker.classname != "player")
		return;
	attacker.rv_stat[MS_DAMAGE_DEALT] = attacker.rv_stat[MS_DAMAGE_DEALT] + damage;
	if (inflictor == attacker)
		stats_fire_hit = TRUE;	// a hitscan shot: MatchStats_FireEnd counts it
	else if (inflictor.rv_weapon && !inflictor.rv_hit)
	{
		inflictor.rv_hit = TRUE;
		attacker.rv_stat[MS_HITS + inflictor.rv_weapon - 1] = attacker.rv_stat[MS_HITS + inflictor.rv_weapon - 1] + 1;
	}
};

// A projectile's shot is counted when it is fired; its hit when it lands.
void(entity missile) MatchStats_Missile =
{
	missile.rv_weapon = stats_firing;
	if (MatchStats_Counting())
		self.rv_stat[MS_SHOTS + stats_firing - 1] = self.rv_stat[MS_SHOTS + stats_firing - 1] + 1;
	stats_firing = 0;	// so MatchStats_FireEnd doesn't count it again
};

void(entity attacker, entity targ) MatchStats_Frag =
{
	if (!MatchStats_Counting())
		return;
	targ.rv_stat[MS_DEATHS] = targ.rv_stat[MS_DEATHS] + 1;
	if (attacker == targ || attacker.classname != "player")
		targ.rv_stat[MS_FRAGS] = targ.rv_stat[MS_FRAGS] - 1;
	else
		attacker.rv_stat[MS_FRAGS] = attacker.rv_stat[MS_FRAGS] + 1;
};

// From Item_Touch, with what the pickup gave.
void(entity p, entity item, float health, float armor) MatchStats_Pickup =
{
	if (!MatchStats_Counting())
		return;
	p.rv_stat[MS_HEALTH] = p.rv_stat[MS_HEALTH] + max(0, health);
	p.rv_stat[MS_ARMOR] = p.rv_stat[MS_ARMOR] + max(0, armor);
	if (item.classname == "item_health_mega")
		p.rv_stat[MS_MEGAS] = p.rv_stat[MS_MEGAS] + 1;
};

// The engine cuts a demo's name to this many characters, without the ".mvd"
// (SV_MVD_Record_f in sv_mvd.c: MAX_MVD_NAME less the extension and the
// string terminator).
const float DEMO_NAME_LENGTH = 58;

// A player or map name as it can go in a file name: lower case letters and
// digits only, at most size characters. Whatever is between them becomes
// one gap ("" to drop it), never at either end: the engine also changes
// upper case, slashes, dots and double underscores in demo names, and the
// statistics file must get the same name.
string(string name, float size, string gap) MatchStats_FileName =
{
	local float i, c;
	local string out, between;

	out = between = "";
	name = strtolower(strdecolorize(name));
	for (i = 0; i < strlen(name) && strlen(out) + strlen(between) < size; i = i + 1)
	{
		c = str2chr(name, i);
		if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9'))
		{
			out = strcat(out, between, chr2str(c));
			between = "";
		}
		else if (out != "")
			between = gap;
	}
	return out;
};

// How many bytes the UTF-8 character at s[i] has, or 0 if it isn't valid.
float(string s, float i) MatchStats_UTF8Length =
{
	local float c, count, low, high, k;

	c = str2chr(s, i);
	if (c < 0x80)
		return 1;
	if (c < 0xC2 || c > 0xF4)
		return 0;
	count = c < 0xE0 ? 2 : c < 0xF0 ? 3 : 4;
	// The second byte's range is narrower after some first bytes, to rule
	// out overlong forms, surrogates and anything above U+10FFFF.
	low = c == 0xE0 ? 0xA0 : c == 0xF0 ? 0x90 : 0x80;
	high = c == 0xED ? 0x9F : c == 0xF4 ? 0x8F : 0xBF;
	for (k = 1; k < count; k = k + 1)
	{
		c = str2chr(s, i + k);
		if (c < low || c > high)
			return 0;
		low = 0x80;
		high = 0xBF;
	}
	return count;
};

// Text as it goes between quotes in a JSON file. Players choose their names,
// so they can hold anything. A byte that isn't valid UTF-8 is written as
// the Quake character the engine shows for it (U+E000 and up).
string(string s) MatchStats_JSON =
{
	local float i, c, count;
	local string out;

	out = "";
	for (i = 0; i < strlen(s); i = i + max(count, 1))
	{
		c = str2chr(s, i);
		count = MatchStats_UTF8Length(s, i);
		if (!count)
			out = strcat(out, sprintf("\\u%04x", 0xE000 + c));
		else if (c < ' ')
			out = strcat(out, sprintf("\\u%04x", c));
		else if (c == '\"' || c == '\\')
			out = strcat(out, "\\", chr2str(c));
		else
			out = strcat(out, substring(s, i, count));
	}
	return out;
};

// The match starts: clear everyone's stats and start recording.
void() MatchStats_StartMatch =
{
	local entity p;
	local string players, name;

	players = "";
	for (p = find(world, classname, "player"); p; p = find(p, classname, "player"))
	{
		MatchStats_Reset(p);
		p.rv_in_match = TRUE;
		name = MatchStats_FileName(p.netname, 12, "");
		players = strcat(players, players == "" ? "" : "-", name == "" ? "player" : name);
	}
	if (stats_name != "")
		strunzone(stats_name);
	// For example duel_graybox_runner-target_20261024-225901. A long map
	// name is cut to fit, so the date and time never are.
	players = strcat("_", players, "_", strftime(TRUE, "%Y%m%d-%H%M%S"));
	stats_name = strzone(strcat(MatchStats_FileName(mapname, DEMO_NAME_LENGTH - strlen(players), "_"), players));
	if (autocvar_rv_record)
	{
		localcmd("record ", stats_name, "\n");
		stats_recording = TRUE;
	}
};

void(filestream f, string key, float value, float comma) MatchStats_WriteValue =
{
	fputs(f, "      \"", key, "\": ", ftos(value), comma ? ",\n" : "\n");
};

// data/matches/<name>.json: the match and each player's statistics.
void() MatchStats_WriteFile =
{
	local filestream f;
	local entity p;
	local float wep, first;

	f = fopen(strcat("matches/", stats_name, ".json"), FILE_WRITE);
	if (f < 0)
	{
		print("RAVAGE: could not write the match statistics\n");
		return;
	}
	fputs(f, "{\n  \"map\": \"", MatchStats_JSON(mapname), "\",\n");
	fputs(f, "  \"date\": \"", strftime(FALSE, "%Y-%m-%dT%H:%M:%SZ"), "\",\n");
	fputs(f, "  \"duration\": ", ftos(rint(time - rv_match_start)), ",\n");
	fputs(f, "  \"demo\": \"", stats_recording ? strcat("demos/", stats_name, ".mvd") : "", "\",\n");
	fputs(f, "  \"players\": [\n");
	first = TRUE;
	for (p = MatchStats_Next(world); p; p = MatchStats_Next(p))
	{
		fputs(f, first ? "" : ",\n", "    {\n      \"name\": \"", MatchStats_JSON(p.netname), "\",\n");
		first = FALSE;
		fputs(f, "      \"forfeited\": ", p.rv_stat[MS_FORFEIT] ? "true" : "false", ",\n");
		MatchStats_WriteValue(f, "frags", p.rv_stat[MS_FRAGS], TRUE);
		MatchStats_WriteValue(f, "deaths", p.rv_stat[MS_DEATHS], TRUE);
		MatchStats_WriteValue(f, "damage_dealt", p.rv_stat[MS_DAMAGE_DEALT], TRUE);
		MatchStats_WriteValue(f, "damage_taken", p.rv_stat[MS_DAMAGE_TAKEN], TRUE);
		MatchStats_WriteValue(f, "health_picked_up", p.rv_stat[MS_HEALTH], TRUE);
		MatchStats_WriteValue(f, "armor_picked_up", p.rv_stat[MS_ARMOR], TRUE);
		MatchStats_WriteValue(f, "mega_health", p.rv_stat[MS_MEGAS], TRUE);
		fputs(f, "      \"weapons\": {\n");
		for (wep = 1; wep <= WEP_COUNT; wep = wep + 1)
			fputs(f, "        \"", W_Name(wep), "\": { \"shots\": ", ftos(p.rv_stat[MS_SHOTS + wep - 1]),
				strcat(", \"hits\": ", ftos(p.rv_stat[MS_HITS + wep - 1]), " }", wep < WEP_COUNT ? ",\n" : "\n"));
		fputs(f, "      }\n    }");
	}
	fputs(f, "\n  ]\n}\n");
	fclose(f);
	print("RAVAGE: match statistics in data/matches/", stats_name, ".json\n");
};

// Whether the scoreboard shows p, from MatchStats_Next. Without warmup
// players come and go, and those who left are only in the file.
float(entity p) MatchStats_OnScoreboard =
{
	return p.classname == "player" || p.rv_stat[MS_FORFEIT];
};

// The match is over: send everyone the statistics and save them.
void() MatchStats_EndMatch =
{
	local entity p;
	local float i, count, duration;

	duration = rint(time - rv_match_start);
	count = 0;
	for (p = MatchStats_Next(world); p; p = MatchStats_Next(p))
		if (MatchStats_OnScoreboard(p))
			count = count + 1;
	WriteByte(MSG_MULTICAST, SVC_CGAMEPACKET);
	WriteByte(MSG_MULTICAST, EV_MATCH_STATS);
	WriteByte(MSG_MULTICAST, count);
	for (p = MatchStats_Next(world); p; p = MatchStats_Next(p))
	{
		if (!MatchStats_OnScoreboard(p))
			continue;
		p.rv_stat[MS_DURATION] = duration;
		WriteByte(MSG_MULTICAST, num_for_edict(p.classname == "leaver" ? p.owner : p) - 1);
		for (i = 0; i < MS_COUNT; i = i + 1)
			WriteShort(MSG_MULTICAST, p.rv_stat[i]);
	}
	multicast('0 0 0', MULTICAST_ALL_R);
	MatchStats_WriteFile();
	while ((p = find(world, classname, "leaver")))
	{
		strunzone(p.netname);
		remove(p);
	}
};

// A few seconds into the scoreboard, so the demo shows it.
void() MatchStats_Frame =
{
	if (stats_recording && rv_match_state == MATCH_OVER && time >= rv_intermission + 3)
	{
		localcmd("stop\n");
		stats_recording = FALSE;
	}
};
