"""Exercise the actual native host without sending valid playback data."""
import os
import struct
import subprocess
import sys

host = sys.argv[1] if len(sys.argv) > 1 else 'build/Orbit.app/Contents/MacOS/OrbitMusic'
frame = struct.pack('<I', 500) + b'x' * 500

def measure(count):
    process = subprocess.Popen([host, '--memory-check'], stdin=subprocess.PIPE, stdout=subprocess.DEVNULL)
    for _ in range(count // 1000):
        process.stdin.write(frame * 1000)
    process.stdin.close()
    _, status, usage = os.wait4(process.pid, 0)
    process.returncode = os.waitstatus_to_exitcode(status)
    assert process.returncode == 0, process.returncode
    print(f'{count} messages, peak RSS {usage.ru_maxrss / 1048576:.2f} MiB')
    return usage.ru_maxrss

small = measure(10000)
large = measure(200000)
assert large < small + 16 * 1048576
for invalid in (struct.pack('<I', 0), struct.pack('<I', 65537), frame[:-1]):
    assert subprocess.run([host, '--memory-check'], input=invalid).returncode == 1
