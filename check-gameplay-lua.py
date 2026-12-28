"""Run the offline Ghostrunner Multiplayer Lua regressions without Steam, UE4 or a game process."""
import os
from pathlib import Path

from lupa.lua54 import LuaRuntime

here = Path(__file__).resolve().parent
trial = here / 'fixtures'
checks = trial / 'steam-perf-trial3-check'
# Lua file APIs on Windows may decode UTF-8 paths using the system code page.
os.chdir(here)
scripts = Path('Steam-P2P-Round7') / 'Scripts'


def read(path):
    return path.read_text(encoding='utf-8-sig')


lua = LuaRuntime()
for script in scripts.glob('*.lua'):
    chunk = lua.eval('loadfile')(script.as_posix())
    assert callable(chunk), chunk

# Only replace the original mock's bootstrap and input/output. Execute the package
# unmodified, with the same world, player, enemy mocks and all Trial3 assertions.
scope = read(checks / 'verify-scope-trial3.lua')
start = scope.index('    assert(loadfile(scripts .. "main.lua", "t", env))()')
end = scope.index('    function client:visible()', start)
bootstrap = '    startClient(client, env, role, controller, gameplay, function(dt) localTime = localTime + dt end)\n'
test = scope[:start] + bootstrap + scope[end:]
lua.globals().scriptRoot = scripts.as_posix() + '/'
lua.globals().baseline = False
samples = {'host': [], 'guest': []}
lua.globals().capture = lambda role, line: samples[role].append(line)
lua.execute(read(here / 'check-transport.lua'), name='@check-transport.lua')
lua.execute('\n'.join([test, read(here / 'check-poses.lua'), read(here / 'check-sessions.lua')]),
            name='@round7-scope-and-poses.lua')

party = LuaRuntime()
party.globals().scriptRoot = scripts.as_posix() + '/'
party.execute('local init, test = dofile("check-four.lua")\n' + scope[:start] +
              bootstrap.replace("startClient(", "init(") + '    return client\nend\ntest(makeClient)\n',
              name='@four.lua')

LuaRuntime().execute(read(here / 'check-mechanisms.lua'), name='@check-mechanisms.lua')
lua = LuaRuntime()
lua.globals().scriptRoot = scripts.as_posix() + '/'
lua.execute(read(here / 'check-killrun.lua'), name='@check-killrun.lua')

LuaRuntime().execute(read(here / 'check-teammate-actions.lua'), name='@check-teammate-actions.lua')
LuaRuntime().execute(read(here / 'check-combat-doors.lua'), name='@check-combat-doors.lua')

kill_checks = ('kill-throttle', 'stream-cache', 'replay-idle', 'blink-tutorial')
for case in [trial / f'verify-{name}.lua' for name in kill_checks] + [checks / 'verify-walls.lua']:
    lua = LuaRuntime()
    module = 'teammate_native.lua' if case.name == 'verify-walls.lua' else 'kills.lua'
    lua.globals().modulePath = (scripts / module).as_posix()
    lua.globals().scriptRoot = scripts.as_posix() + '/'
    lua.globals().baseline = False
    lua.execute(read(case), name='@' + case.name)

for role, lines in samples.items():
    assert lines and any(line.startswith('X ') for line in lines), role
    target = here / f'poses-{role}.txt'
    target.write_bytes(''.join(lines).encode('ascii'))
    print(f'{target.name}: {len(lines)} Lua-generated test lines', flush=True)
for filename in ('check-teammate.lua', 'check-room-ui.lua', 'check-chat.lua'):
    lua = LuaRuntime()
    lua.globals().scriptRoot = scripts.as_posix() + '/'
    lua.execute(read(here / filename), name='@' + filename)

print('Lua gameplay, HUD, lobby and chat PASS', flush=True)