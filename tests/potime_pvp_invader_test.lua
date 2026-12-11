-- Lua 5.1: lua tests/potime_pvp_invader_test.lua /path/to/Quests
-- Pure mocks: no database writes, server reloads or gameplay clients.
--
-- During a guild's open PvP window, an invader (a visitor from another guild, see Client:IsGuildPVPInvader() in the
-- server) must be able to use the Plane of Time dials even when their own guild's timeline has live boss deadlines,
-- and entering the host's Time B must not write the host's timeline onto the invader's character.
local root = arg[1] or ".";
local checks = 0;
local function check(ok, text) assert(ok, text); checks = checks + 1; end

local NOW = os.time();
local DURATION = 6 * 86400 + 18 * 3600;
local HOST_GUILD, OWN_GUILD = 100, 111;
local OWN_TIMELINE, HOST_TIMELINE = 113001, 102001;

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

local function timers(active)
	local t = {};
	for i = 1, 12 do t[i] = active and tostring(math.floor((NOW + 200000) / 100)) or "0" end
	return table.concat(t, ";");
end

local function timeline_globals(id, guild, active)
	return {
		["time_guild_"..id] = tostring(guild),
		["time_kills_"..id] = "00000;00000;000000000000000000;0000;0000;0",
		["time_timers_"..id] = timers(active),
		["time_cycle_"..id] = string.format("%d;%d;0", NOW - 1000, NOW - 1000 + DURATION),
	};
end

local function make_eq(zoneGuild, controllerGlobals)
	local eq = { signals = {}, targetGlobals = {}, setGlobals = {} };
	function eq.get_zone_guild_id() return zoneGuild end
	function eq.get_qglobals(a, b)
		if b ~= nil then return controllerGlobals end
		return a.globals;
	end
	function eq.signal(...) eq.signals[#eq.signals + 1] = { ... } end
	function eq.target_global(...) eq.targetGlobals[#eq.targetGlobals + 1] = { ... } end
	function eq.set_global(...) eq.setGlobals[#eq.setGlobals + 1] = { ... } end
	function eq.debug() end
	return eq;
end

local function make_client(charID, opts)
	local c = { id = charID, level = 65, globals = opts.globals or {}, invader = opts.invader == true, messages = {} };
	function c:CharacterID() return self.id end
	function c:GetName() return "Char"..self.id end
	function c:GetGM() return false end
	function c:GetLevel() return self.level end
	function c:GetHP() return 100 end
	function c:GetRaid()
		return { valid = true, RaidCount = function() return 10 end, GetID = function() return 77 end };
	end
	function c:Message(color, text) self.messages[#self.messages + 1] = text end
	if not opts.legacyServer then function c:IsGuildPVPInvader() return self.invader end end
	return c;
end

local function click_dial(env, client)
	env.event_click_door({
		self = client,
		door = { GetDoorID = function() return 8 end, GetOpenType = function() return 57 end, SetOpenType = function() end },
	});
end

-- ---------------------------------------------------------------- Time A dials (potimea/player.lua)
local ownTimeline = timeline_globals(OWN_TIMELINE, OWN_GUILD, true);
local ownGlobals = { time_instance = tostring(OWN_TIMELINE), time_instance_guild = tostring(OWN_GUILD) };

-- Baseline rule is unchanged: a non-invader bound to another guild's live timeline is still turned away.
do
	local eq = make_eq(HOST_GUILD, ownTimeline);
	local env = load_script("potimea/player.lua", eq);
	local visitor = make_client(301, { globals = ownGlobals, invader = false });
	click_dial(env, visitor);
	check(#eq.signals == 0, "a non-invader bound to another guild's live timeline must still be refused");
	check(visitor.messages[1] and visitor.messages[1]:find("bound to another guild's thread of time", 1, true),
		"the refusal message must be shown to a non-invader");
end

-- An invader with the same live own-guild timeline is not turned away, and enters the host's timeline fresh.
do
	local eq = make_eq(HOST_GUILD, ownTimeline);
	local env = load_script("potimea/player.lua", eq);
	local invader = make_client(302, { globals = ownGlobals, invader = true });
	click_dial(env, invader);
	check(#invader.messages == 0, "an invader must not be refused at the dial");
	check(#eq.signals == 1, "an invader's dial click must reach the Time A controller");
	check(eq.signals[1][4] == "302;2;77;0", "an invader must enter with no saved timeline, got "..tostring(eq.signals[1] and eq.signals[1][4]));
end

-- Scripts deployed before the server build (the client has no IsGuildPVPInvader call): Time behaves exactly as before.
do
	local eq = make_eq(HOST_GUILD, ownTimeline);
	local env = load_script("potimea/player.lua", eq);
	local legacy = make_client(305, { globals = ownGlobals, legacyServer = true });
	click_dial(env, legacy);
	check(#eq.signals == 0 and legacy.messages[1] ~= nil, "without the server call, a foreign live timeline is refused exactly as before");
end

-- An invader with no saved timeline at all behaves the same.
do
	local eq = make_eq(HOST_GUILD, ownTimeline);
	local env = load_script("potimea/player.lua", eq);
	local invader = make_client(303, { globals = {}, invader = true });
	click_dial(env, invader);
	check(#invader.messages == 0 and #eq.signals == 1 and eq.signals[1][4] == "303;2;77;0", "an unbound invader enters normally");
end

-- A host-guild member bound to the host's own live timeline still re-enters it.
do
	local hostTimeline = timeline_globals(HOST_TIMELINE, HOST_GUILD, true);
	local eq = make_eq(HOST_GUILD, hostTimeline);
	local env = load_script("potimea/player.lua", eq);
	local member = make_client(304, { globals = { time_instance = tostring(HOST_TIMELINE), time_instance_guild = tostring(HOST_GUILD) }, invader = false });
	click_dial(env, member);
	check(#member.messages == 0 and #eq.signals == 1 and eq.signals[1][4] == "304;2;77;"..HOST_TIMELINE,
		"a host member keeps their own timeline binding");
end

-- ---------------------------------------------------------------- Time B controller (potimeb/223077.lua)
local function new_controller()
	local eq = make_eq(HOST_GUILD, {});
	local env = load_script("potimeb/223077.lua", eq);
	env.SetupNewInstance(nil);   -- initialises the valid-player list and the timeline generation
	return env, eq;
end

-- Writing the host's timeline onto an invader's character is what locked invaders out of their own guild's Time.
do
	local env, eq = new_controller();
	local invader = make_client(402, { invader = true });
	env.SavePlayerInstance(invader);
	check(#eq.targetGlobals == 0, "an invader's character must not be bound to the host's timeline");
	check(#eq.setGlobals == 0, "an invader must not refresh the host timeline's character-pointer records");
end

-- Hosts (and allies in a host-led raid) are bound exactly as before.
do
	local env, eq = new_controller();
	local member = make_client(404, { invader = false });
	env.SavePlayerInstance(member);
	local names = {};
	for _, call in ipairs(eq.targetGlobals) do names[call[1]] = call[2] end
	check(#eq.targetGlobals == 3, "a host member must still be bound to the timeline (3 character globals)");
	check(names.time_instance ~= nil and names.time_instance_guild == tostring(HOST_GUILD) and names.time_instance_generation ~= nil,
		"a host member's binding must name the host guild");
	check(#eq.setGlobals == 1, "a host member must still refresh the timeline's generation record");
end

-- Scripts deployed before the server build: the controller binds everyone exactly as before.
do
	local env, eq = new_controller();
	local legacy = make_client(405, { legacyServer = true });
	env.SavePlayerInstance(legacy);
	check(#eq.targetGlobals == 3 and #eq.setGlobals == 1, "without the server call, binding is unchanged");
end

print("potime pvp invader checks passed: "..checks);
