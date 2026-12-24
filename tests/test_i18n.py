import runpy
import unittest
from pathlib import Path


enable = runpy.run_path(str(Path(__file__).resolve().parents[1] / "一键开启中文.command"))["enable_i18n"]

FLAG = b'async function flag(a,b,c){return a.getExperimentEnabled("enable-i18n")}'
LOCALE = b'appConfigLocale:window.__APP_CONFIG__?.locale||void 0'
INIT = (
    b'let state=flag(exp,store,dev);state.then(x=>{});\n'
    b'let ui=init({enabled:state,storageService:store(),' + LOCALE + b',autoSwitchMode:"post_tos"});'
    b'let off=watch(exp,store,dev,(on,db,local)=>{local=db?.["enable-i18n"]!==void 0;'
    b'!on||local?(pending=void 0,ui.setEnabled(on,db)):pending=()=>{ui.setEnabled(!0,\ndb)}'
    b'},state),dispose=ui.dispose;'
)
EXTRACTED = (
    b'let dev=false,state=flag(exp,store,dev),ui=init({enabled:state,storageService:store(),'
    + LOCALE + b',autoSwitchMode:"post_tos"});\n'
    b'sync({i18n:ui,mendelProvider:exp,authStateProvider:auth,loadStorage:store,'
    b'devModeEnabled:dev,bootEnabledPromise:state});'
)
SYNC = (
    b'function sync({i18n:a,mendelProvider:b,authStateProvider:c,loadStorage:d,'
    b'devModeEnabled:f,bootEnabledPromise:g}){'
    b'let off=watch(b,d,f,(on,db)=>{on?(ready(),a.setEnabled(!0,db)):'
    b'(a.locale!=="en"&&(mode="allowed"),a.setEnabled(!1,db))},g),dispose=a.dispose;}'
)


class LanguagePatch(unittest.TestCase):
    def test_243_extracted_watcher(self):
        js = FLAG + SYNC + b'other.setEnabled(!1,db);' + EXTRACTED
        expected = (js.replace(b'enabled:state', b'enabled:true')
                    .replace(LOCALE, b'appConfigLocale:"zh-CN"')
                    .replace(b'a.setEnabled(!1,db)', b'void 0'))
        for version in ("2.43.1", "2.43.2"):
            self.assertEqual(enable(js, version), expected)

    def test_243_rejects_unrelated_watcher(self):
        for js in (EXTRACTED, SYNC * 2 + EXTRACTED,
                   SYNC + EXTRACTED.replace(b'bootEnabledPromise:state', b'bootEnabledPromise:other'),
                   SYNC + EXTRACTED.replace(b'loadStorage:store', b'loadStorage:other'),
                   SYNC + EXTRACTED.replace(b'i18n:ui', b'i18n:other'),
                   SYNC.replace(b'a.setEnabled(!1,db)', b'other.setEnabled(!1,db)') + EXTRACTED,
                   SYNC.replace(b'a.setEnabled(!1,db)', b'void 0') + b'a.setEnabled(!1,db);' + EXTRACTED,
                   SYNC.replace(b'a.setEnabled(!1,db)', b'a.setEnabled(!1,other)') + EXTRACTED,
                   SYNC.replace(b'a.setEnabled(!0,db)', b'a.setEnabled(!1,db)') + EXTRACTED):
            with self.subTest(js=js), self.assertRaises(ValueError):
                enable(FLAG + js, "2.43.1")

    def test_243(self):
        js = FLAG + INIT + b'other.setEnabled(on,db);'
        expected = (js.replace(b'enabled:state', b'enabled:true')
                    .replace(LOCALE, b'appConfigLocale:"zh-CN"')
                    .replace(b'ui.setEnabled(on,db)', b'on&&ui.setEnabled(on,db)'))
        self.assertEqual(enable(js, "2.43.0"), expected)

    def test_243_rejects_unverified_or_ambiguous_input(self):
        for js in (FLAG + INIT * 2, FLAG.replace(b'enable-i18n', b'other') + INIT,
                   FLAG + INIT.replace(b'store()', b'other()'),
                   FLAG + INIT.replace(b'watch(exp,store,dev', b'watch(exp,store,other'),
                   FLAG + INIT.replace(b'},state)', b'},other)'),
                   FLAG + INIT.replace(b'"enable-i18n"', b'"other"'),
                   FLAG + INIT.replace(b'ui.setEnabled(on,db)', b'other.setEnabled(on,db)'),
                   FLAG + INIT.replace(b'enabled:state', b'enabled:other')):
            with self.subTest(js=js), self.assertRaises(ValueError):
                enable(js, "2.43.1")

    def test_previous_versions(self):
        for version, call, storage in (
            ("2.41.3", b'flag(exp,()=>ready.then(x=>x.storageService))', b''),
            ("2.42.0", b'flag(exp,store)', b'storageService:store(),'),
        ):
            with self.subTest(version=version):
                js = FLAG + b'init({enabled:' + call + b',' + storage + LOCALE + b'})'
                self.assertEqual(enable(js, version),
                                 FLAG + b'init({enabled:true,' + storage + b'appConfigLocale:"zh-CN"})')


if __name__ == "__main__":
    unittest.main()
