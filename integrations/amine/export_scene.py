#!/usr/bin/env python3
"""Rebuild native preview from the vendored, unmodified Amine renderer. Requires Chrome and pydantic.
Run with the principal backend venv: backend/.venv/bin/python integrations/amine/export_scene.py
"""
import base64
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from threading import Event, Thread

HERE = Path(__file__).resolve().parent
SOURCE = HERE / 'source'
TARGET = HERE.parents[1] / 'godot/assets/template_world'

def export_snapshot():
    """Build export data without ever opening the integrated atelier's save database."""
    sys.path.insert(0, str(SOURCE / 'backend'))
    from app import database
    original_path = database.DB_PATH
    with tempfile.TemporaryDirectory(prefix='gmix-amine-export-db-') as directory:
        # Importing simulation constructs its module-level persistent engine too.
        # Redirect before that import, even when the caller already imported database.
        database.DB_PATH = Path(directory) / 'export.db'
        try:
            from app.simulation import SimulationEngine
            engine = SimulationEngine(persist=False)
            return {'raw': engine.state.model_dump(mode='json'), 'gameId': 'native-export', 'clock': {'period': 0}}
        finally:
            database.DB_PATH = original_path


def main():
    snapshot = export_snapshot()
    done = Event()
    failure = []
    class Handler(SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(SOURCE / 'backend/app'), **kwargs)
        def log_message(self, *_args): pass
        def payload(self, data, content='application/json'):
            self.send_response(200); self.send_header('Content-Type', content); self.end_headers()
            self.wfile.write(data)
        def do_GET(self):
            if self.path == '/':
                self.payload((SOURCE/'backend/app/static/game3d.html').read_bytes(), 'text/html'); return
            if self.path == '/api/v2/tablet':
                self.payload(json.dumps(snapshot).encode()); return
            if self.path == '/api/v2/tablet/layout':
                self.payload(b'{"stock":{"forme":"I"},"production":{"tampons":{}}}'); return
            if self.path == '/static/game3d.js':
                js=(SOURCE/'backend/app/static/game3d.js').read_text()
                js=js.replace('  animate();', '  /* Export geometry before the animation/render loop. */')
                js=js.replace('startGame().catch((error)', 'startGame().then(exportAmineScene).catch((error)')
                js=js.replace('  console.error(error);', "  fetch('/__export', {method:'POST',body:JSON.stringify({error:String(error.stack)})}); console.error(error);")
                js=(HERE/'export_scene.js').read_text()+'\n'+js
                self.payload(js.encode(), 'text/javascript'); return
            super().do_GET()
        def do_POST(self):
            if self.path != '/__export': self.send_error(404); return
            try:
                scene=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
                if 'error' in scene: raise RuntimeError(scene['error'])
                TARGET.mkdir(parents=True, exist_ok=True)
                for i,(key,data) in enumerate(scene.pop('images').items()):
                    filename=f'texture_{i:03d}.png'
                    (TARGET/filename).write_bytes(base64.b64decode(data.split(',',1)[1]))
                    for material in scene['materials'].values():
                        if material.get('map',{} ) and material['map']['image']==key:
                            material['map']['image']=filename
                (TARGET/'scene.json').write_text(json.dumps(scene,separators=(',',':')))
                print(f"Exported {len(scene['geometries'])} original geometries, {len(scene['materials'])} materials, {i+1} textures", flush=True)
                self.payload(b'{}')
            except Exception as exc:
                failure.append(exc); self.send_error(500)
            finally: done.set()
    chrome=shutil.which('google-chrome') or '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
    server=ThreadingHTTPServer(('127.0.0.1',0), Handler)
    Thread(target=server.serve_forever,daemon=True).start()
    with tempfile.TemporaryDirectory(prefix='gmix-amine-export-') as profile:
        with open(Path(profile)/'chrome.log','wb') as log:
            proc=subprocess.Popen([chrome,'--headless=new','--no-first-run','--no-default-browser-check',
              '--enable-webgl','--use-angle=swiftshader','--enable-unsafe-swiftshader',
              f'--user-data-dir={profile}',f'http://127.0.0.1:{server.server_port}/'], stdout=log,stderr=log)
            try:
                if not done.wait(55):
                    print((Path(profile)/'chrome.log').read_text()[-5000:]); raise RuntimeError('Renderer export timed out')
                if failure: raise failure[0]
            finally:
                proc.terminate()
                try: proc.wait(timeout=5)
                except subprocess.TimeoutExpired: proc.kill(); proc.wait()
                server.shutdown()
if __name__ == '__main__': main()
