import unittest
from refresh_blood_pin import release_metadata, PLATFORMS, REPO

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
