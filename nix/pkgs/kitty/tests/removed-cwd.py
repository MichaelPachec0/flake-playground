# Run by the kitty install check as `kitty +launch removed-cwd.py`.
#
# A launch with no explicit directory resolves kitty's own working directory
# in Child.__init__. Unpatched, that raises FileNotFoundError once the
# directory is gone. Patched, an empty or relative path falls back to the home
# directory and an absolute path is left alone.
import os
import sys
import tempfile

from kitty.child import Child

home = os.path.expanduser('~')
gone = tempfile.mkdtemp()
os.chdir(gone)
os.rmdir(gone)
try:
    os.getcwd()
except FileNotFoundError:
    pass
else:
    sys.exit('setup failed: the removed working directory still resolves')

failed = False
for cwd, want in (('', home), ('relative/dir', home), ('/absolute/dir', '/absolute/dir')):
    try:
        got = Child(['true'], cwd).cwd
    except OSError as err:
        print(f'FAIL cwd={cwd!r}: raised {err!r}')
        failed = True
        continue
    if got != want:
        print(f'FAIL cwd={cwd!r}: got {got!r}, want {want!r}')
        failed = True
    else:
        print(f'ok   cwd={cwd!r} -> {got!r}')
sys.exit(1 if failed else 0)
