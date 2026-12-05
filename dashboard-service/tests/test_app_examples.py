import io
import zipfile
import subprocess
from native_build import compile_native
from turbo_dashboard.app_examples import examples, export
from turbo_dashboard.app_package import build_package, read_package, validate_app
from turbo_dashboard.app_wire import encode


def test_all_builtins_fit_existing_runtime(tmp_path):
    docs=examples();assert len(docs)==4
    assert len({d['id'] for d in docs.values()})==4
    report=export(tmp_path)
    for stem,doc in docs.items():
        assert doc['permissions']==[]
        assert validate_app(doc)['valid']
        blob=(tmp_path/(stem+'.zip')).read_bytes()
        assert blob==build_package(doc)==build_package(examples()[stem])
        read_package(blob)
        assert report[stem]['wireBytes']==len(encode(doc))<=20480
        with zipfile.ZipFile(io.BytesIO(blob)) as z:
            assert sum(i.file_size for i in z.infolist())<=20480
        reachable={doc['entry']}
        for _ in range(4):
            for page in doc['pages']:
                if page['id'] in reachable:
                    reachable.update(c['action']['target'] for c in page['components'] if c['kind']=='button' and c['action']['type']=='page')
        assert reachable=={p['id'] for p in doc['pages']}
        for page in doc['pages']:
            assert any(c['kind']=='button' for c in page['components'])
            assert all(c['action']['type'] in ('page','exit') for c in page['components'] if c['kind']=='button')


def test_complex_examples_have_images_and_disclaimers():
    docs=examples()
    for key in ('TurboAppSDKWeather','TurboAppSDKMusic','TurboAppSDKDevice'):
        doc=docs[key];assert doc['assets'] and ('示例' in doc['name'] or key=='TurboAppSDKMusic')
        assert any(c['kind']=='image' for p in doc['pages'] for c in p['components'])
    assert len(docs['TurboAppSDKMusic']['pages'])==4
    assert len(docs['TurboAppSDKWeather']['pages'])==3


def test_examples_native_views_under_sanitizers(tmp_path):
    exe = tmp_path/'views'
    compile_native(exe, 'test_view.c', 'app.c', 'app_view.c')
    for stem,doc in examples().items():
        wire=tmp_path/(stem+'.tap');wire.write_bytes(encode(doc))
        subprocess.run([str(exe),str(wire)],check=True,capture_output=True,timeout=60)
