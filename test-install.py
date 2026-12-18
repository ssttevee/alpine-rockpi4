"""Run inside disposable Alpine: remap paths in memory, never expose a device."""
import hashlib
import os
from pathlib import Path
import subprocess
import struct
import zlib
import tempfile
import unittest

SCRIPT = Path(__file__).with_name('install-emmc.sh')
CID = '0123456789abcdef' * 2
SECTORS = 60620800
CLEAR = '--clear-backup-gpt'

class Install(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.src = self.root/'dev/mmcblk1'
        self.dst = self.root/'dev/mmcblk0'
        self.data = os.urandom(4194304)
        self.sha = hashlib.sha256(self.data).hexdigest()
        for file, value in {
            'proc/device-tree/model':'Radxa ROCK Pi 4B+', 'proc/swaps':'Filename Type',
            'proc/self/mountinfo':'1 2 179:1 / /media/mmcblk1p1 ro - vfat /dev/mmcblk1p1 ro',
            'sys/block/loop0/loop/backing_file':'/media/mmcblk1p1/boot/modloop-rockpi4',
            'etc/apk/repositories':'/media/mmcblk1p1/apks',
            'sys/block/mmcblk0/device/type':'MMC','sys/block/mmcblk1/device/type':'SD',
            'sys/block/mmcblk0/device/cid':CID,'sys/block/mmcblk1/device/cid':'a'*32,
            'sys/block/mmcblk0/device/name':'SLD32G','sys/block/mmcblk0/size':'60620800',
            'sys/block/mmcblk0/queue/logical_block_size':'512',
            'sys/block/mmcblk1/size':'30535680','sys/block/mmcblk1/dev':'0:0','sys/block/mmcblk0/dev':'0:0',
            'sys/block/mmcblk0/ro':'0','sys/class/block/mmcblk0/dev':'179:8',
            'sys/class/block/mmcblk0p1/dev':'179:9','sys/class/block/mmcblk1p1/dev':'179:1',
        }.items():self.put(file,value)
        for name in ['mmcblk0','mmcblk0p1']:(self.root/'sys/class/block'/name/'holders').mkdir()
        (self.root/'dev').mkdir();(self.root/'run').mkdir()
        self.src.write_bytes(self.data+b'extra'); self.dst.write_bytes(b'original')
        with self.dst.open('r+b') as disk:
            disk.truncate(SECTORS * 512)

    def snapshot(self):
        with self.dst.open('rb') as disk:
            prefix = disk.read(len(self.data)+512)
            disk.seek(-34*512, 2)
            return prefix, disk.tell(), disk.read()

    def gpt(self, primary=None, backup=None, last=4095):
        entries = b'p'*32 + struct.pack('<QQ', 2048, last) + bytes(16384-48)
        with self.dst.open('r+b') as disk:
            disk.seek(446)
            disk.write(struct.pack('<4xB3xII', 0xee, 1, SECTORS-1)+bytes(48)+b'\x55\xaa')
            disk.seek(-34*512, 2)
            disk.write(b'Z'*512)
            for lba, table, changes in [(1, 2, primary), (SECTORS-1, SECTORS-33, backup)]:
                fields = dict(signature=b'EFI PART', revision=65536, size=92, crc=0, reserved=0,
                              here=lba, other=SECTORS-lba, first=34, last=SECTORS-34,
                              guid=b'g'*16, table=table, count=128, width=128, array_crc=zlib.crc32(entries))
                fields.update(changes or {})
                header = bytearray(struct.pack('<8s4I4Q16sQ3I', *fields.values()))
                struct.pack_into('<I', header, 16, zlib.crc32(header))
                disk.seek(lba*512)
                disk.write(header+bytes(420))
                disk.seek(table*512)
                disk.write(entries)

    def test_gpt_default(self):
        self.gpt()
        self.execute(self.sha, '--write', CID)
        self.assertIn('GPT', self.execute(self.sha, ok=True))

    def test_clear(self):
        self.execute(self.sha, '--write', CID, CLEAR)
        self.gpt()
        self.execute(self.sha, CLEAR)
        self.execute(self.sha, '--write', 'a'*32, CLEAR)
        self.execute(self.sha, '--write', CID, CLEAR, 'extra')
        out = self.execute(self.sha, '--write', CID, CLEAR, ok=True)
        self.assertIn(f'{SECTORS-33}..{SECTORS-1}', out)
        self.assertIn('BACKUP GPT CLEARED', out)
        prefix, pos, tail = self.snapshot()
        self.assertTrue(prefix == self.data+bytes(512))
        self.assertEqual(pos, (SECTORS-34)*512)
        self.assertTrue(tail == b'Z'*512 + bytes(33*512))

    def test_single_marker(self):
        for offset, marker in [(450,b'\xee'), (512,b'EFI PART'), (-512,b'EFI PART')]:
            with self.subTest(offset=offset), self.dst.open('r+b', buffering=0) as disk:
                disk.seek(offset, 2 if offset < 0 else 0)
                disk.write(marker)
                self.execute(self.sha, '--write', CID)
                self.execute(self.sha, '--write', CID, CLEAR)
                disk.seek(-len(marker), 1); disk.write(bytes(len(marker)))

    def test_invalid_pair(self):
        self.gpt(last=SECTORS-33)
        self.execute(self.sha, '--write', CID, CLEAR)
        for changes in [dict(here=1), dict(other=2), dict(first=35), dict(last=SECTORS-33),
                        dict(table=SECTORS-34), dict(count=256), dict(width=256), dict(size=96),
                        dict(guid=b'f'*16), dict(table=2**32+SECTORS-33), dict(revision=0)]:
            with self.subTest(changes=changes):
                self.gpt(backup=changes)
                self.execute(self.sha, '--write', CID, CLEAR)
        for offset in [466, 512+16, 1024, -512+16, -33*512]:
            with self.subTest(offset=offset), self.dst.open('r+b', buffering=0) as disk:
                self.gpt()
                disk.seek(offset, 2 if offset < 0 else 0)
                byte = disk.read(1)[0]; disk.seek(-1, 1); disk.write(bytes([byte ^ 1]))
                self.execute(self.sha, '--write', CID, CLEAR)

    def test_geometry(self):
        self.put('sys/block/mmcblk0/queue/logical_block_size','4096')
        self.execute(self.sha, '--write', CID)
        self.put('sys/block/mmcblk0/queue/logical_block_size','512')
        self.put('sys/block/mmcblk0/size', str(SECTORS+1))
        self.execute(self.sha, '--write', CID)

    def put(self,name,value):
        f=self.root/name;f.parent.mkdir(parents=True,exist_ok=True);f.write_text(value+'\n')

    def run_script(self,*args,flush1=':',flush2=':'):
        # Only substitute the fixed path prefix and kernel-specific device checks.
        code=SCRIPT.read_text().replace('root=\n','root='+str(self.root)+'\n').replace('blocks=256','blocks=1')
        self.assertIn('root='+str(self.root),code)
        code=code.replace('[ -b ', '[ -f ').replace('iflag=direct','iflag=fullblock').replace('\nsync\n','\n:\n')
        flush = 'blockdev --flushbufs "$dst"'
        code = code.replace(flush, flush1, 1).replace(flush, flush2)
        return subprocess.run(['sh','-c',code,'install',*args],input='',capture_output=True,text=True,timeout=12)

    def execute(self,*args,ok=False):
        old=self.snapshot()
        result=self.run_script(*args)
        self.assertEqual(result.returncode==0,ok,result.stdout+result.stderr)
        if not ok or '--write' not in args:self.assertTrue(self.snapshot()==old, 'unexpected write')
        return result.stdout

    def test_valid(self):
        self.assertIn('CHECK ONLY',self.execute(self.sha,ok=True))
        with self.dst.open('r+b') as disk:
            disk.seek(len(self.data)); disk.write(b'untouched')
        self.assertIn('READBACK VERIFIED',self.execute(self.sha,'--write',CID,ok=True))
        self.assertEqual(self.snapshot()[0], self.data+b'untouched'+bytes(503))

    def test_short_source(self):
        self.src.write_bytes(b'partial')
        self.execute(hashlib.sha256(b'partial').hexdigest(),'--write',CID)

    def test_bad_readback(self):
        self.gpt()
        tail = self.snapshot()[2]
        result=self.run_script(self.sha,'--write',CID,CLEAR,
                               flush1='dd if=/dev/zero of="$dst" bs=512 count=1 conv=notrunc')
        self.assertNotEqual(result.returncode,0)
        self.assertIn('READBACK FAILED',result.stderr)
        self.assertNotIn('READBACK VERIFIED',result.stdout)
        self.assertTrue(self.snapshot()[2] == tail)

    def test_bad_backup_readback(self):
        self.gpt()
        result=self.run_script(self.sha,'--write',CID,CLEAR,
                               flush2='dd if="$tmp/backup" of="$dst" bs=512 seek="$end" conv=notrunc')
        self.assertNotEqual(result.returncode,0)
        self.assertIn('backup GPT readback failed',result.stderr)
        self.assertNotIn('READBACK VERIFIED',result.stdout)

    def test_refusals(self):
        self.execute(self.sha,'--write','a'*32);self.execute(self.sha,'--write');self.execute('0'*64,'--write',CID)
        self.execute(self.sha,'--yes',CID)
        for file,value in [('sys/block/mmcblk0/device/type','SD'),('sys/block/mmcblk0/ro','1'),('sys/block/mmcblk0/size','1'),('proc/device-tree/model','other'),('etc/apk/repositories','/media/mmcblk0p1/apks'),('proc/swaps','header\n/dev/mmcblk0p1'),('proc/self/mountinfo','1 2 179:1 / /media/mmcblk1p1 ro - vfat /dev/mmcblk1p1 ro\n2 1 179:9 / /mnt ro - vfat /dev/alias ro')]:
            with self.subTest(file=file):
                path=self.root/file;prior=path.read_bytes();self.put(file,value)
                self.execute(self.sha,'--write',CID);path.write_bytes(prior)
        self.put('sys/class/block/mmcblk0p1/holders/dm-0','busy');self.execute(self.sha,'--write',CID)

if __name__=='__main__':unittest.main()
