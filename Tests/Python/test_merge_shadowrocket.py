import importlib.util
from pathlib import Path
import tempfile,subprocess,sys,unittest,json
ROOT=Path(__file__).resolve().parents[2]
spec=importlib.util.spec_from_file_location('routing_merge',ROOT/'scripts/merge_shadowrocket.py')
module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
FRAGMENT='''[General]
tun-excluded-routes = 10.20.30.107/32, 10.20.30.1/32, 127.0.0.1/32, 224.0.0.251/32, ::1/128, ff02::fb/128
[Rule]
IP-CIDR,10.20.30.107/32,DIRECT,no-resolve
IP-CIDR,10.20.30.1/32,DIRECT,no-resolve
IP-CIDR,127.0.0.1/32,DIRECT,no-resolve
'''
ORIGINAL='''# synthetic company fixture, no real accounts
[General]
dns-server = system
tun-excluded-routes = 203.0.113.9/32
[Proxy]
FixtureNode = socks5, proxy.invalid, 1080, user=FIXTURE, password=NOT_A_REAL_CREDENTIAL
[Rule]
IP-CIDR,10.0.0.0/8,CompanyProxy,no-resolve
DOMAIN-SUFFIX,company.invalid,CompanyProxy
FINAL,CompanyProxy
[Host]
intranet.company.invalid = 10.0.0.5
'''
class MergeTests(unittest.TestCase):
 def test_preserves_company_nodes_dns_and_rules(self):
  result=module.merge(ORIGINAL,FRAGMENT)
  for line in ORIGINAL.splitlines():
   if not line.startswith('tun-excluded-routes'):self.assertIn(line,result)
  self.assertIn('203.0.113.9/32, 10.20.30.107/32',result)
  self.assertLess(result.index('IP-CIDR,10.20.30.107'),result.index('IP-CIDR,10.0.0.0/8'))
  self.assertNotIn('IP-CIDR,10.0.0.0/8,DIRECT',result)
 def test_idempotent(self):
  a=module.merge(ORIGINAL,FRAGMENT);self.assertEqual(module.merge(a,FRAGMENT),a)
 def test_creates_missing_sections(self):
  result=module.merge('[Proxy]\nNode = FIXTURE\n',FRAGMENT)
  self.assertIn('[General]',result);self.assertIn('[Rule]',result);self.assertIn('Node = FIXTURE',result)
 def test_rejects_broad_or_public_bypasses(self):
  for cidr in ['0.0.0.0/0','10.0.0.0/8','198.18.0.1/32','8.8.8.8/32','::/0']:
   with self.assertRaises(ValueError):module.merge(ORIGINAL,FRAGMENT.replace('10.20.30.107/32',cidr))
 def test_rejects_unexpected_fields_or_duplicate_sections(self):
  with self.assertRaises(ValueError):module.merge(ORIGINAL,FRAGMENT.replace('[General]','[General]\ndns-server=8.8.8.8'))
  with self.assertRaises(ValueError):module.merge(ORIGINAL+'[Rule]\n',FRAGMENT)
  with self.assertRaises(ValueError):module.merge(ORIGINAL,FRAGMENT.replace('DIRECT,no-resolve','CompanyProxy,no-resolve'))
 def test_cli_preserves_original_and_reopens_output(self):
  with tempfile.TemporaryDirectory() as d:
   p=Path(d);src=p/'original.conf';frag=p/'patch.txt';out=p/'merged.conf'
   src.write_text(ORIGINAL);frag.write_text(FRAGMENT)
   run=subprocess.run([sys.executable,str(ROOT/'scripts/merge_shadowrocket.py'),'--input',str(src),'--fragment',str(frag),'--output',str(out)],capture_output=True,text=True)
   self.assertEqual(run.returncode,0,run.stderr);self.assertEqual(src.read_text(),ORIGINAL)
   self.assertEqual(out.read_text(),module.merge(ORIGINAL,FRAGMENT))
   self.assertTrue(json.loads((p/'merged.conf.merge-report.json').read_text())['input_unchanged'])
   again=subprocess.run([sys.executable,str(ROOT/'scripts/merge_shadowrocket.py'),'--input',str(src),'--fragment',str(frag),'--output',str(out)],capture_output=True,text=True)
   self.assertNotEqual(again.returncode,0);self.assertEqual(src.read_text(),ORIGINAL)
 def test_cli_never_overwrites_source(self):
  with tempfile.TemporaryDirectory() as d:
   p=Path(d);src=p/'original.conf';frag=p/'patch.txt';src.write_text(ORIGINAL);frag.write_text(FRAGMENT)
   run=subprocess.run([sys.executable,str(ROOT/'scripts/merge_shadowrocket.py'),'--input',str(src),'--fragment',str(frag),'--output',str(src)],capture_output=True,text=True)
   self.assertNotEqual(run.returncode,0);self.assertEqual(src.read_text(),ORIGINAL)
if __name__=='__main__': unittest.main(verbosity=2)
