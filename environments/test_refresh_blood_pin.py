import unittest
import json
import shutil
import tempfile
from pathlib import Path
from unittest.mock import patch

import refresh_blood_pin
from refresh_blood_pin import FILES, PLATFORMS, REPO, ROOT, release_metadata

class TestRelease(unittest.TestCase):
    def setUp(self):
        self.tag='v0.0.27'; self.old={p:str(i)*64 for i,p in enumerate(PLATFORMS,1)}
        self.assets=[{'name':f'blood-0.0.27-{p}.tar.gz','digest':'sha256:'+str(i)*64,'browser_download_url':f'{REPO}/releases/download/{self.tag}/blood-0.0.27-{p}.tar.gz'} for i,p in enumerate(PLATFORMS,4)]
        self.release={'tag_name':self.tag,'assets':self.assets,'draft':False,'prerelease':False}
        self.refs={'refs/tags/'+self.tag:'a'*40,'refs/tags/'+self.tag+'^{}':'b'*40}
        self.sums={a['name']:a['digest'][7:] for a in self.assets}
    def resolve(self, current='0.0.26'):
        return release_metadata(self.release,current,self.old,self.refs,self.sums)
    def test_upgrade(self):
        new, hashes, commit=self.resolve(); self.assertEqual(new,'0.0.27'); self.assertEqual(commit,'b'*40); self.assertEqual(len(hashes),3)
    def test_no_downgrade(self): self.assertIsNone(self.resolve('0.1.0'))
    def test_prerelease(self):
        self.release['prerelease']=True
        with self.assertRaises(ValueError): self.resolve()
    def test_missing_platform(self):
        self.assets.pop()
        with self.assertRaises(ValueError): self.resolve()
    def test_bad_hash(self):
        self.sums[self.assets[0]['name']]='0'*64
        with self.assertRaises(ValueError): self.resolve()
    def test_wrong_url(self):
        self.assets[0]['browser_download_url']='https://example.org/archive'
        with self.assertRaises(ValueError): self.resolve()
    def test_no_tag(self):
        self.refs.clear()
        with self.assertRaises(ValueError): self.resolve()

    def test_official_annotated_tag_is_peeled(self):
        tag_object = {"ref":"refs/tags/"+self.tag,"object":{"type":"tag","sha":"a"*40}}
        peeled = {"sha":"a"*40,"object":{"type":"commit","sha":"b"*40}}
        with patch.object(refresh_blood_pin, "fetch", side_effect=[json.dumps(tag_object).encode(),json.dumps(peeled).encode()]):
            self.assertEqual(refresh_blood_pin.official_refs(self.tag),self.refs)

    def test_candidate_updates_current_consumers(self):
        # Use the current checkout to catch stale paths and missed compiler pins.
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            for name in (*FILES, 'core/SHA256SUMS', 'core/BLOOD_HISTORY_SHA256SUMS'):
                (root/name).parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(ROOT/name, root/name)
            current = (root/'core/SHA256SUMS').read_text().split()[1].split('-')[1]
            new = f"{int(current.split('.')[0]) + 1}.0.0"
            metadata = json.dumps(self.release).replace('0.0.27', new).encode()
            sums = ''.join(f'{digest}  {name}\n' for name, digest in self.sums.items()).replace('0.0.27', new).encode()
            tag = 'f' * 40
            with patch.object(refresh_blood_pin, 'ROOT', root), \
                 patch.object(refresh_blood_pin, 'fetch', side_effect=[metadata, sums]), \
                 patch.object(refresh_blood_pin, 'official_refs', return_value={f'refs/tags/v{new}':tag}):
                refresh_blood_pin.main()
            for name in ('bin/build-core', 'bin/build-blood-tools', 'bin/dev-stack', 'bin/with-blood',
                         'bootstrap.sh', 'core/desktop.blood', 'core/map.blood', 'environments/verify.sh'):
                self.assertIn(new, (root/name).read_text(), name)
            self.assertIn('rev='+tag, (root/'bin/build-blood-tools').read_text())
            for asset in json.loads(metadata)['assets']:
                self.assertIn(asset['digest'][7:]+'  '+asset['name'], (root/'core/SHA256SUMS').read_text())
            self.assertNotIn('bin/build-switchblade', FILES)
