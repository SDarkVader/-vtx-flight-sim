"""Exercise the desktop revision form offline. Replace only its browser storage and UI."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zipfile


WORKSPACES = Path(__file__).resolve().parents[1] / "packaging" / "workspaces"


class InspectionIdentity(unittest.TestCase):
    def test_revision_import(self):
        with tempfile.TemporaryDirectory() as tmp:
            apps = Path(tmp)
            with zipfile.ZipFile(WORKSPACES / "workspaces.zip") as archive:
                archive.extractall(apps, [name for name in archive.namelist() if name.startswith("inspection/")])
            subprocess.run([sys.executable, "-B", "-c",
                            "from build import integrate; from pathlib import Path; import sys; integrate(Path(sys.argv[1]))",
                            tmp], cwd=WORKSPACES, check=True)
            folder = apps / "inspection"
            (folder / "package.json").write_text('{"type":"module"}', encoding="utf8")
            # Make the real form available to the test without saving anything to IndexedDB.
            js = folder / "inspector.js"
            source = js.read_text("utf8").replace("import {addRevision,", "import {")
            js.write_text(source + "\nexport {showImport};\n", encoding="utf8")
            subprocess.run(["node", "--input-type=module"], cwd=folder, check=True, input=FORM_TEST, text=True)


FORM_TEST = r"""
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {File} from 'node:buffer';
import {showImport} from './inspector.js';

const baseline = {id:'demo-a', name:'Demo A', kind:'Aircraft'};
const geometry = 'v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n';
const visual = createHash('sha256').update(geometry).digest('hex');
const revision = {schema:1, vehicleId:'demo-b', name:'Demo B', revision:'R1', kind:'Aircraft', visual};
const saved = [];
globalThis.addRevision = row => saved.push(row);
globalThis.location = {hash:''};
globalThis.document = {querySelector:()=>({})};
globalThis.setTimeout = () => 0;

async function submit(selected, manifest) {
    const elements = {};
    const form = {elements, querySelector:()=>({})}, status = {};
    const root = {querySelector:id=>({'#revision-form':form, '#import-result':status}[id] || {})};
    showImport(root, {rows:[], reload:async()=>{}}, selected);
    for (const [,name,value] of root.innerHTML.matchAll(/<input name="(\w+)"[^>]*?value="([^"]*)"/g)) {
        elements[name] = {value};
    }
    for (const name of ['kind','rev','config','runtime','physics','repoRef','notes']) elements[name] = {value:''};
    elements.manifest = {files:[new Blob([JSON.stringify(manifest)])]};
    elements.assets = {files:[new File([geometry], 'triangle.obj')]};
    elements.telemetry = {files:[]};
    await form.onsubmit({preventDefault(){}});
    return status.textContent;
}

assert.match(await submit(baseline, revision), /vehicle ID/i);
assert.match(await submit(baseline, {...revision, vehicleId:'DEMO-A'}), /vehicle ID/i);
assert.equal(saved.length, 0);
await submit(undefined, revision);
assert.equal(saved[0].key, 'demo-b@R1');
assert.equal(saved[0].name, 'Demo B');
assert.equal(saved[0].identity.visual, visual);
assert.equal(saved[0].primary, 'triangle.obj');
await submit(baseline, {...revision, vehicleId:'demo-a'});
assert.equal(saved[1].key, 'demo-a@R1');
await submit(baseline, {schema:1, revision:'R2'});
assert.equal(saved[2].key, 'demo-a@R2');
assert.match(await submit(undefined, {...revision, schema:9}), /unsupported revision manifest/i);
assert.match(await submit(undefined, {...revision, visual:'0'.repeat(64)}), /visual differs/i);
assert.equal(saved.length, 3);
console.log('7 inspector cases passed. Wrong ID, case mismatch, new model, matching ID, no manifest ID, schema and visual checks.');
"""


if __name__ == "__main__":
    unittest.main()
