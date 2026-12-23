/*
	Game rule tests, used by tests/game.sh.

	Enabled with "set rv_gametest <case>" on the server, one case per server
	run. The players are server-side bots (no client program needed), named
	"alpha" and "beta". Each case is one function, called every frame until
	it calls GameTest_Pass or GameTest_Fail, which print the result and quit
	the server. gt_step counts through its steps and GameTest_Since is the
	time spent in the current one.
*/

var string autocvar_rv_gametest = "";
float gt_step;
float gt_step_time;
float gt_done;
entity gt_a;
entity gt_b;

void(float step) GameTest_Step =
{
	gt_step = step;
	gt_step_time = time;
};

float() GameTest_Since =
{
	return time - gt_step_time;
};

void() GameTest_Pass =
{
	if (gt_done)
		return;
	print("RAVAGE gametest: ok ", autocvar_rv_gametest, "\n");
	localcmd("quit\n");
	gt_done = TRUE;
};

void(string why) GameTest_Fail =
{
	if (gt_done)
		return;
	print("RAVAGE gametest: FAIL ", autocvar_rv_gametest, ": ", why, "\n");
	localcmd("quit\n");
	gt_done = TRUE;
};

// Connects a bot as a player.
entity(string name) GameTest_Bot =
{
	local entity oldself, bot;

	oldself = self;
	bot = spawnclient();
	if (bot)
	{
		self = bot;
		forceinfokey(bot, "name", name);
		bot.netname = strzone(name);
		SetNewParms();
		ClientConnect();
		PutClientInServer();
		self = oldself;
	}
	else
		GameTest_Fail("no free player slot");
	return bot;
};

// Stands both players on open floor in duel_graybox, dist apart, alpha
// facing beta.
void(float dist) GameTest_FaceOff =
{
	setorigin(gt_a, '0 -300 24.03');
	setorigin(gt_b, [dist, -300, 24.03]);
	gt_a.velocity = gt_b.velocity = '0 0 0';
	gt_a.v_angle = '0 0 0';
	gt_a.health = gt_b.health = 100;
	gt_a.armorvalue = gt_b.armorvalue = 0;
};

// Fires one shot from a player, giving them the weapon and ammo for it.
void(entity p, float wep) GameTest_Fire =
{
	local entity oldself;

	oldself = self;
	self = p;
	self.items = self.items | W_ItemBit(wep);
	W_SetAmmo(self, wep, 10);
	self.weapon = wep;
	self.attack_finished = 0;
	W_Fire(wep);
	self = oldself;
};

// Readies both players up. The match starts after the countdown.
void() GameTest_ReadyUp =
{
	gt_a.rv_ready = gt_b.rv_ready = TRUE;
};

//
// Cases, in the order tests/game.sh lists them.
//

// A grenade that hits a player directly hurts them.
void() GameTest_Grenade =
{
	switch (gt_step)
	{
	case 0:		// hits only count during a match
		GameTest_ReadyUp();
		GameTest_Step(1);
		break;
	case 1:		// straight at beta, who has health to spare
		if (rv_match_state != MATCH_PLAYING)
			break;
		GameTest_FaceOff(100);
		gt_b.health = 250;
		GameTest_Fire(gt_a, WEP_GRENADE);
		GameTest_Step(2);
		break;
	case 2:
		if (find(world, classname, "grenade"))
			break;
		if (GameTest_Since() > 1)
			GameTest_Fail("the grenade missed beta");
		else if (gt_a.rv_stat[MS_DAMAGE_DEALT] != 100)
			GameTest_Fail(sprintf("a direct hit did %g damage, not 100", gt_a.rv_stat[MS_DAMAGE_DEALT]));
		else if (gt_a.rv_stat[MS_HITS + WEP_GRENADE - 1] != 1)
			GameTest_Fail(sprintf("a direct hit counted as %g hits", gt_a.rv_stat[MS_HITS + WEP_GRENADE - 1]));
		// At alpha's feet, to go off on its timer in range of both.
		GameTest_FaceOff(100);
		gt_a.v_angle = '90 0 0';
		GameTest_Fire(gt_a, WEP_GRENADE);
		GameTest_Step(3);
		break;
	case 3:
		if (find(world, classname, "grenade"))
			break;
		if (GameTest_Since() < 2.4)
			GameTest_Fail("the grenade did not wait for its timer");
		else if (gt_a.health >= 100 || gt_b.health >= 100)
			GameTest_Fail(sprintf("a timed explosion left alpha at %g and beta at %g health", gt_a.health, gt_b.health));
		else
			GameTest_Pass();
		break;
	}
};

// Weapons fire at their set rate whatever the frame rate is.
void() GameTest_FireRate =
{
	GameTest_Fail("not written");
};

// A player out of ammo can shoot again once they pick some up.
void() GameTest_EmptyWeapon =
{
	static float clicks, last_click;

	switch (gt_step)
	{
	case 0:	// hold fire with two weapons and no ammo at all
		gt_a.items = IT_SHOTGUN | IT_MACHINEGUN;
		gt_a.weapon = WEP_MACHINEGUN;
		gt_a.ammo_bullets = 0;
		gt_a.button0 = TRUE;
		GameTest_Step(1);
		return;

	case 1:	// it clicks a few times, not every frame
		if (gt_a.rv_noammo_time != last_click)
		{
			last_click = gt_a.rv_noammo_time;
			clicks = clicks + 1;
		}
		if (GameTest_Since() < 1.8)
			return;
		if (gt_a.weapon != WEP_MACHINEGUN || gt_a.ammo_bullets != 0)
			GameTest_Fail("the empty machine gun fired or was put away");
		// Shells for the other weapon.
		W_SetAmmo(gt_a, WEP_SHOTGUN, 10);
		GameTest_Step(2);
		return;

	case 2:	// still holding fire, the shotgun comes out and shoots
		if (gt_a.ammo_shells == 10 && GameTest_Since() < 0.3)
			return;
		if (gt_a.weapon != WEP_SHOTGUN || gt_a.ammo_shells == 10)
			GameTest_Fail(strcat("holding fire did not switch to the shotgun (weapon ", ftos(gt_a.weapon), ", shells ", ftos(gt_a.ammo_shells), ")"));
		else if (clicks < 2 || clicks > 5)
			GameTest_Fail(strcat("the empty gun clicked ", ftos(clicks), " times in 1.8 seconds"));
		else
			GameTest_Pass();
	}
};

// Mega health gives its full 100 before it starts ticking down.
void() GameTest_Mega =
{
	local entity item, oldself;

	switch (gt_step)
	{
	case 0:	// stand on it at 100 health
		GameTest_FaceOff(300);
		item = find(world, classname, "item_health_mega");
		setorigin(gt_a, item.origin + '0 0 25');
		GameTest_Step(1);
		return;

	case 1:	// picked up: the whole 100 is there
		if (gt_a.health == 100 && GameTest_Since() < 2)
			return;
		if (gt_a.health != 200)
			GameTest_Fail(strcat("health is ", ftos(gt_a.health), " after the pickup"));
		GameTest_Step(2);
		return;

	case 2:	// and stays for a second
		if (GameTest_Since() < 0.9)
		{
			if (gt_a.health != 200)
				GameTest_Fail(strcat("ticked down after ", ftos(GameTest_Since()), " seconds"));
			return;
		}
		if (GameTest_Since() < 1.1)
			return;
		if (gt_a.health != 199)
			GameTest_Fail(strcat("health is ", ftos(gt_a.health), " after a second"));
		// Half way to the next tick, pick up more. The map has no small
		// health, so make one.
		if (GameTest_Since() < 1.5)
			return;
		gt_a.health = 150;
		oldself = self;
		self = spawn();
		setorigin(self, gt_a.origin);
		item_health_small();
		self = oldself;
		GameTest_Step(3);
		return;

	case 3:	// the next tick is still on time
		if (GameTest_Since() < 0.7)
			return;
		if (gt_a.health != 154)
			GameTest_Fail(strcat("health is ", ftos(gt_a.health), " after picking up 5 at 150"));
		GameTest_Pass();
		return;
	}
};

// Two players never end up inside each other at a teleporter's exit.
void() GameTest_Teleport =
{
	local entity trig, dest;

	// Whatever else happens, two living players may never overlap.
	tracebox(gt_a.origin, VEC_HULL_MIN, VEC_HULL_MAX, gt_a.origin, MOVE_NORMAL, gt_a);
	if (trace_startsolid && trace_ent == gt_b && gt_a.health > 0 && gt_b.health > 0)
	{
		GameTest_Fail(strcat("players inside each other in step ", ftos(gt_step)));
		return;
	}

	trig = find(world, classname, "trigger_teleport");
	switch (gt_step)
	{
	case 0:
		// Alpha stands in a teleporter with no target. No map entity has
		// one, and neither do the players, so it must do nothing.
		GameTest_FaceOff(300);
		dest = spawn();
		dest.classname = "info_teleport_destination";
		dest.targetname = "gt_exit";
		setorigin(dest, '300 -300 24');
		trig = spawn();
		trig.classname = "trigger_teleport";
		trig.solid = SOLID_TRIGGER;
		trig.touch = Teleport_Touch;
		setsize(trig, '-32 -32 -24', '32 32 32');
		setorigin(trig, '0 -300 24');
		GameTest_Step(1);
		break;
	case 1:
		if (gt_a.teleport_time)
			GameTest_Fail("a teleporter with no target moved the player");
		else if (GameTest_Since() > 0.3)
		{
			// Now the exit is where beta stands, in full armor.
			gt_b.armorvalue = 200;
			gt_b.armortype = 0.8;
			trig.target = "gt_exit";
			trig.touch = Teleport_Touch;
			GameTest_Step(2);
		}
		break;
	case 2:
		if (!gt_a.teleport_time)
		{
			if (GameTest_Since() > 0.3)
				GameTest_Fail("the teleporter did nothing");
		}
		else if (gt_b.health > 0 || gt_a.health != 100 || gt_a.frags != 1 || gt_b.frags != 0)
			GameTest_Fail("arriving on beta was not alpha's frag");
		else
		{
			// Both back alive, and into the countdown.
			trig.solid = SOLID_NOT;
			self = gt_a;
			PutClientInServer();
			self = gt_b;
			PutClientInServer();
			self = world;
			GameTest_ReadyUp();
			GameTest_Step(3);
		}
		break;
	case 3:
		if (rv_match_state != MATCH_COUNTDOWN)
			break;
		GameTest_FaceOff(300);
		trig.solid = SOLID_TRIGGER;
		setorigin(trig, trig.origin);
		GameTest_Step(4);
		break;
	case 4:
		// Nobody can attack now, so alpha waits for beta to move away.
		if (gt_a.teleport_time || gt_b.health != 100)
			GameTest_Fail("beta was attacked during the countdown");
		else if (GameTest_Since() > 0.3)
		{
			setorigin(gt_b, '0 -100 24.03');
			GameTest_Step(5);
		}
		break;
	case 5:
		if (gt_a.teleport_time)
			GameTest_Pass();
		else if (GameTest_Since() > 0.3)
			GameTest_Fail("the teleporter stayed shut with its exit clear");
		break;
	}
};

// Reaching the frag limit together goes to overtime.
void() GameTest_FragLimitTie =
{
	GameTest_Fail("not written");
};

// A forfeited match keeps both players' statistics.
void() GameTest_Forfeit =
{
	GameTest_Fail("not written");
};

// The server recovers when everyone leaves after a match.
void() GameTest_MatchOver =
{
	GameTest_Fail("not written");
};

// The statistics file is valid JSON and names the demo that was recorded.
void() GameTest_MatchFile =
{
	local filestream f;
	local string line, demo, names;

	switch (gt_step)
	{
	case 0:
		// Too long for a demo name, in a folder, and cut right at a dot.
		mapname = "Test/a_community__arena_with_12.a_long_name";
		GameTest_ReadyUp();
		GameTest_Step(1);
		return;
	case 1:
		if (rv_match_state == MATCH_PLAYING)
			GameTest_Step(2);
		return;
	case 2:
		// Let the recording start.
		if (GameTest_Since() < 0.5)
			return;
		// A quote, a backslash, control characters, valid UTF-8 (U+00E9 and
		// the Quake character U+E090), and at the end a cut off one.
		// The engine cleans up names between frames, so set them last.
		gt_a.netname = "al\"p\\h\ta\x07";
		gt_b.netname = strcat("be", chr2str(0xC3, 0xA9), chr2str(0xEE, 0x82, 0x90), "ta", chr2str(0xEE, 0x82));
		Rules_StartIntermission();
		break;
	}

	f = fopen(strcat("matches/", stats_name, ".json"), FILE_READ);
	if (f < 0)
	{
		GameTest_Fail("no statistics file");
		return;
	}
	demo = names = "";
	while ((line = fgets(f)))
	{
		if (strstrofs(line, "\"demo\": ") >= 0)
			demo = substring(line, 11, -3);
		else if (strstrofs(line, "\"name\": ") >= 0)
			names = strcat(names, substring(line, 14, -1));
	}
	fclose(f);
	if (names != strcat("\"al\\\"p\\\\h\\u0009a\\u0007\",\"be", chr2str(0xC3, 0xA9), chr2str(0xEE, 0x82, 0x90), "ta\\ue0ee\\ue082\","))
	{
		GameTest_Fail(strcat("the player names are not valid JSON: ", names));
		return;
	}
	if (demo != strcat("demos/", stats_name, ".mvd"))
	{
		GameTest_Fail(strcat("the statistics name another demo: ", demo));
		return;
	}
	f = fopen(demo, FILE_READ);
	if (f < 0)
	{
		GameTest_Fail(strcat("the statistics name a demo that does not exist: ", demo));
		return;
	}
	fclose(f);
	GameTest_Pass();
};

void() GameTest_Frame =
{
	if (autocvar_rv_gametest == "" || gt_done)
		return;
	if (time > 40)
	{
		GameTest_Fail(strcat("timed out in step ", ftos(gt_step)));
		return;
	}
	if (!gt_a)
	{
		// Let the map settle first.
		if (time < 1.5)
			return;
		gt_a = GameTest_Bot("alpha");
		gt_b = GameTest_Bot("beta");
		GameTest_Step(0);
		return;
	}
	switch (autocvar_rv_gametest)
	{
	case "grenade":			GameTest_Grenade(); break;
	case "firerate":		GameTest_FireRate(); break;
	case "emptyweapon":		GameTest_EmptyWeapon(); break;
	case "mega":			GameTest_Mega(); break;
	case "teleport":		GameTest_Teleport(); break;
	case "fraglimit_tie":	GameTest_FragLimitTie(); break;
	case "forfeit":			GameTest_Forfeit(); break;
	case "matchover":		GameTest_MatchOver(); break;
	case "matchfile":		GameTest_MatchFile(); break;
	default:				GameTest_Fail("no such case");
	}
};
