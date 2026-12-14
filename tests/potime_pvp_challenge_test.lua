-- Lua 5.1: lua tests/potime_pvp_challenge_test.lua /path/to/Quests
-- Pure mocks: no database writes, server reloads or gameplay clients.
--
-- A guild's PvP window starts with a challenge (see #pvpinstance in the server). Invaders win the host's thread of time
-- by completing a Phase 1 trial with enough of them alive in its lane. Lane caps are doubled during the challenge so a
-- host can always reach invaders, and a host that lost cannot start a new attempt for a while.
local root = arg[1] or ".";
local checks = 0;
local function check(ok, text) assert(ok, text); checks = checks + 1; end

local function load_script(path, eq)
	local env = setmetatable({ eq = eq }, { __index = _G });
	env.require = function(name)
		assert(name == "potime_cycle", "unexpected require "..tostring(name));
		local module = assert(loadfile(root.."/lua_modules/potime_cycle.lua"));
		setfenv(module, setmetatable({}, { __index = _G }));
		return module();
	end;
	local chunk = assert(loadfile(root.."/"..path));
	setfenv(chunk, env);
	chunk();
	return env;
end

-- eq mock. opts.state is what eq.get_guild_pvp_state() returns (nil = a server build without the call).
local function make_eq(opts)
	local eq = { signals = {}, emotes = {}, claims = 0, clients = {}, penalty = opts.penalty };
	function eq.get_zone_guild_id() return 100 end
	function eq.get_qglobals() return {} end
	function eq.signal(...) eq.signals[#eq.signals + 1] = { ... } end
	function eq.cross_zone_signal_npc_by_npc_type_id(...) eq.signals[#eq.signals + 1] = { ... } end
	function eq.zone_emote(color, text) eq.emotes[#eq.emotes + 1] = text end
	function eq.debug() end
	function eq.set_timer() end
	function eq.stop_timer() end
	function eq.target_global() end
	function eq.set_global() end
	function eq.get_entity_list()
		return { GetClientByCharID = function(_, id) return eq.clients[id] or { valid = false } end };
	end
	if opts.state then function eq.get_guild_pvp_state() return opts.state end end
	if opts.state then function eq.guild_pvp_win_count() return 6 end end
	if opts.state then
		function eq.guild_pvp_claim()
			eq.claims = eq.claims + 1;
			return true;
		end
	end
	if opts.penaltyCall then function eq.guild_pvp_penalty_active() return eq.penalty == true end end
	return eq;
end

local function make_client(id, x, y, opts)
	opts = opts or {};
	local c = { valid = true, id = id, x = x, y = y, hp = opts.hp or 100, invader = opts.invader == true, gm = opts.gm == true, messages = {} };
	function c:CharacterID() return self.id end
	function c:GetName() return "Char"..self.id end
	function c:GetGM() return self.gm end
	function c:GetHP() return self.hp end
	function c:GetX() return self.x end
	function c:GetY() return self.y end
	function c:GetLevel() return 65 end
	function c:Message(color, text) self.messages[#self.messages + 1] = text end
	function c:IsGuildPVPInvader() return self.invader end
	return c;
end

-- The Water trial is region 4: y between 725 and 1000.
local WATER_Y, EARTH_Y = 850, 1700;

local function controller(state)
	local eq = make_eq({ state = state });
	local env = load_script("potimeb/223077.lua", eq);
	env.SetupNewInstance(nil);
	return env, eq;
end

local function add_players(env, eq, specs)
	for i, s in ipairs(specs) do
		local id = 1000 + i;
		eq.clients[id] = make_client(id, -40, s.y, { invader = s.invader, hp = s.hp, gm = s.gm });
		env.AddValidPlayer(id, 4);
	end
end

local function group(n, y, invader, extra)
	local t = {};
	for _ = 1, n do t[#t + 1] = { y = y, invader = invader, hp = extra and extra.hp, gm = extra and extra.gm } end
	return t;
end
local function concat(...)
	local out = {};
	for _, t in ipairs({ ... }) do for _, v in ipairs(t) do out[#out + 1] = v end end
	return out;
end

-- ---------------------------------------------------------------- invader win (potimeb/223077.lua)
do -- six invaders alive in the Water lane when it completes: they win
	local env, eq = controller("challenge");
	add_players(env, eq, concat(group(6, WATER_Y, true), group(3, WATER_Y, false)));
	env.CheckInvaderWin(4);
	check(eq.claims == 1, "six invaders alive in the lane must win the challenge");
	check(#eq.emotes == 1, "the win is announced in the zone");
end

do -- five is not enough
	local env, eq = controller("challenge");
	add_players(env, eq, concat(group(5, WATER_Y, true), group(4, WATER_Y, false)));
	env.CheckInvaderWin(4);
	check(eq.claims == 0, "five invaders must not win");
end

do -- a dead invader does not count
	local env, eq = controller("challenge");
	add_players(env, eq, concat(group(5, WATER_Y, true), group(1, WATER_Y, true, { hp = 0 })));
	env.CheckInvaderWin(4);
	check(eq.claims == 0, "a dead invader must not count toward the win");
end

do -- invaders in the wrong lane do not count for the completed lane
	local env, eq = controller("challenge");
	add_players(env, eq, concat(group(3, WATER_Y, true), group(6, EARTH_Y, true)));
	env.CheckInvaderWin(4);
	check(eq.claims == 0, "only invaders standing in the completed lane count");
end

do -- the host and its allies never count, whatever their number
	local env, eq = controller("challenge");
	add_players(env, eq, group(12, WATER_Y, false));
	env.CheckInvaderWin(4);
	check(eq.claims == 0, "host-side players must not count as invaders");
end

do -- staff do not count
	local env, eq = controller("challenge");
	add_players(env, eq, concat(group(5, WATER_Y, true), group(1, WATER_Y, true, { gm = true })));
	env.CheckInvaderWin(4);
	check(eq.claims == 0, "a GM must not count toward the win");
end

for _, state in ipairs({ "none", "held", "claimed" }) do
	local env, eq = controller(state);
	add_players(env, eq, group(9, WATER_Y, true));
	env.CheckInvaderWin(4);
	check(eq.claims == 0, "no claim can be made while the window is "..state);
end

do -- a server build without the new calls: nothing happens
	local env, eq = controller(nil);
	add_players(env, eq, group(9, WATER_Y, true));
	env.CheckInvaderWin(4);
	check(eq.claims == 0, "scripts on an old server build never claim");
end

do -- the win check is wired into trial completion
	local f = assert(io.open(root.."/potimeb/223077.lua", "rb"));
	local text = f:read("*a"); f:close();
	local body = text:match("function SetTrialCompleted%(t%)(.-)\nend\n");
	check(body and body:find("CheckInvaderWin(t)", 1, true), "SetTrialCompleted must call CheckInvaderWin");
end

-- ---------------------------------------------------------------- lane caps
do
	local env = controller("challenge");
	for lane = 1, 5 do check(env.LaneCap(lane) == 36, "Phase 1 lane "..lane.." holds 36 during the challenge") end
	check(env.LaneCap(6) == 36 and env.LaneCap(7) == 18 and env.LaneCap(8) == 36, "Phase 2 regions are unchanged");
end
for _, state in ipairs({ "none", "held", "claimed" }) do
	local env = controller(state);
	for lane = 1, 5 do check(env.LaneCap(lane) == 18, "Phase 1 lane "..lane.." holds 18 when the window is "..state) end
end
do
	local env = controller(nil);
	check(env.LaneCap(4) == 18, "an old server build keeps the original lane cap");
end

-- ---------------------------------------------------------------- Time A: cap and penalty (potimea/219053.lua)
local function timeA(state, penalty, penaltyCall)
	local eq = make_eq({ state = state, penalty = penalty, penaltyCall = penaltyCall });
	local env = load_script("potimea/219053.lua", eq);
	return env, eq;
end
local function dial_click(env, eq, client)
	eq.clients[client.id] = client;
	env.event_signal({ signal = 3, data = client.id..";2;77;0" });
end

do
	local env = timeA("challenge");
	check(env.LaneCap() == 36, "Time A lets a Phase 1 lane hold 36 during the challenge");
	env = timeA("none");
	check(env.LaneCap() == 18, "Time A keeps 18 per lane outside a challenge");
	env = timeA(nil);
	check(env.LaneCap() == 18, "Time A on an old server build keeps 18");
end

do -- the host cannot start a new attempt while its penalty runs
	local env, eq = timeA("claimed", true, true);
	local host = make_client(501, 0, 0, { invader = false });
	dial_click(env, eq, host);
	check(#eq.signals == 0, "a penalised host must not start an attempt");
	check(host.messages[1] and host.messages[1]:find("cannot start a new attempt", 1, true), "the host is told why");
end

do -- invaders may still start one
	local env, eq = timeA("claimed", true, true);
	local invader = make_client(502, 0, 0, { invader = true });
	dial_click(env, eq, invader);
	check(#eq.signals >= 1 and #invader.messages == 0, "an invader may start an attempt while the host is penalised");
end

do -- no penalty: normal start
	local env, eq = timeA("none", false, true);
	local host = make_client(503, 0, 0, { invader = false });
	dial_click(env, eq, host);
	check(#eq.signals >= 1 and #host.messages == 0, "without a penalty the host starts normally");
end

do -- scripts on a server build without the penalty call: normal start
	local env, eq = timeA(nil, false, false);
	local host = make_client(504, 0, 0, { invader = false });
	dial_click(env, eq, host);
	check(#eq.signals >= 1 and #host.messages == 0, "an old server build never blocks the start");
end

print("potime pvp challenge checks passed: "..checks);
