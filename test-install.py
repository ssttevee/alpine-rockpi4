"""Run inside disposable Alpine: remap paths in memory, never expose a device."""
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).with_name('install-emmc.sh')
CID = '0123456789abcdef' * 2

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
            'sys/block/mmcblk1/size':'30535680','sys/block/mmcblk1/dev':'0:0','sys/block/mmcblk0/dev':'0:0',
            'sys/block/mmcblk0/ro':'0','sys/class/block/mmcblk0/dev':'179:8',
            'sys/class/block/mmcblk0p1/dev':'179:9','sys/class/block/mmcblk1p1/dev':'179:1',
        }.items():self.put(file,value)
        for name in ['mmcblk0','mmcblk0p1']:(self.root/'sys/class/block'/name/'holders').mkdir()
        (self.root/'dev').mkdir();(self.root/'run').mkdir()
        self.src.write_bytes(self.data+b'extra'); self.dst.write_bytes(b'original')

    def put(self,name,value):
        f=self.root/name;f.parent.mkdir(parents=True,exist_ok=True);f.write_text(value+'\n')

    def execute(self,*args,ok=False):
        # Only substitute the fixed path prefix and kernel-specific device checks.
        code=SCRIPT.read_text().replace('root=\n','root='+str(self.root)+'\n').replace('blocks=256','blocks=1')
        self.assertIn('root='+str(self.root),code)
        code=code.replace('[ -b ', '[ -f ').replace('iflag=direct','iflag=fullblock').replace('blockdev --flushbufs',':')
        old=self.dst.read_bytes()
        result=subprocess.run(['sh','-c',code,'install',*args],input='',capture_output=True,text=True,timeout=12)
        self.assertEqual(result.returncode==0,ok,result.stdout+result.stderr)
        if not ok or '--write' not in args:self.assertEqual(self.dst.read_bytes(),old)
        return result.stdout

    def test_valid(self):
        self.assertIn('CHECK ONLY',self.execute(self.sha,ok=True))
        self.dst.write_bytes(bytes(len(self.data))+b'untouched')
        self.assertIn('READBACK VERIFIED',self.execute(self.sha,'--write',CID,ok=True))
        self.assertEqual(self.dst.read_bytes(),self.data+b'untouched')

    def test_short_source(self):
        self.src.write_bytes(b'partial')
        self.execute(hashlib.sha256(b'partial').hexdigest(),'--write',CID)

    def test_bad_readback(self):
        self.dst.write_bytes(bytes(len(self.data)))
        code=SCRIPT.read_text().replace('root=\n','root='+str(self.root)+'\n').replace('blocks=256','blocks=1')
        code=code.replace('[ -b ', '[ -f ').replace('iflag=direct','iflag=fullblock')
        code=code.replace('blockdev --flushbufs "$dst"', 'truncate -s 0 "$dst"')
        self.assertIn('root='+str(self.root),code)
        result=subprocess.run(['sh','-c',code,'install',self.sha,'--write',CID],capture_output=True,text=True,timeout=12)
        self.assertNotEqual(result.returncode,0)
        self.assertIn('READBACK FAILED',result.stderr)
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
