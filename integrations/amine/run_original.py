#!/usr/bin/env python3
"""Launch the original complete Amine application, independently of the principal game."""
import os
from pathlib import Path
import sys

root = Path(__file__).resolve().parent / 'source'
os.chdir(root)
sys.path.insert(0, str(root / 'backend'))
import uvicorn
uvicorn.run('app.main:app', host='127.0.0.1', port=int(os.environ.get('AMINE_PORT', '8011')))
