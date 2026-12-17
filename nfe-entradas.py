"""Consulta e armazenamento de NF-e destinadas ao FrigOvino."""
import base64
from contextlib import closing
from datetime import date
from decimal import Decimal
import gzip
import io
import json
import os
import re
import sqlite3
import ssl
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.error import HTTPError
from urllib.parse import parse_qs, urlsplit
from urllib.request import Request, urlopen
import xml.etree.ElementTree as ET
import zlib

CNPJ = '05745731000180'
ORIGIN = 'https://agricolalucas.github.io'
AUTH = 'https://zueiatlyevcawqomkjht.supabase.co/auth/v1/user'
ENVIRONMENT = os.environ.get('ENTRADAS_AMBIENTE', '1')
if ENVIRONMENT not in ('1', '2'):
    raise ValueError('ENTRADAS_AMBIENTE deve ser 1 (produção) ou 2 (homologação)')
SEFAZ = ('https://hom1.nfe.fazenda.gov.br' if ENVIRONMENT == '2' else 'https://www1.nfe.fazenda.gov.br') + '/NFeDistribuicaoDFe/NFeDistribuicaoDFe.asmx'
NS = '{http://www.portalfiscal.inf.br/nfe}'
WSDL = 'http://www.portalfiscal.inf.br/nfe/wsdl/NFeDistribuicaoDFe'
ROUTE = '/nfe/entradas-homologacao' if ENVIRONMENT == '2' else '/nfe/entradas'
PORT = 8792 if ENVIRONMENT == '2' else 8791
PAGE_SIZE = 50


def connect():
    path = os.environ['ENTRADAS_DB_HOMOLOGACAO' if ENVIRONMENT == '2' else 'ENTRADAS_DB']
    db = sqlite3.connect(path, timeout=1)
    db.row_factory = sqlite3.Row
    return db


def initialize(db):
    db.execute('CREATE TABLE IF NOT EXISTS fiscal_environment (id INTEGER PRIMARY KEY CHECK (id = 1), environment TEXT NOT NULL)')
    marker = db.execute('SELECT environment FROM fiscal_environment WHERE id=1').fetchone()
    if marker and marker['environment'] != ENVIRONMENT:
        raise ValueError('Banco de dados pertence a outro ambiente fiscal')
    if not marker:
        if ENVIRONMENT == '2' and db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name IN ('cursor_dfe','notes','cancellations')").fetchone():
            raise ValueError('Homologação exige um banco de dados novo e separado da produção')
        db.execute('INSERT INTO fiscal_environment VALUES (1,?)', (ENVIRONMENT,))
        db.commit()
    db.executescript("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS cursor_dfe (
            id INTEGER PRIMARY KEY CHECK (id = 1), nsu INTEGER NOT NULL,
            maximum INTEGER NOT NULL, last_sync INTEGER NOT NULL, next_sync INTEGER NOT NULL
        );
        INSERT OR IGNORE INTO cursor_dfe VALUES (1, 0, 0, 0, 0);
        CREATE TABLE IF NOT EXISTS notes (
            key TEXT PRIMARY KEY, issued TEXT NOT NULL, issuer TEXT NOT NULL,
            issuer_doc TEXT NOT NULL, amount INTEGER NOT NULL, situation TEXT NOT NULL, xml BLOB
        );
        CREATE INDEX IF NOT EXISTS notes_issued ON notes (issued DESC, key DESC);
        CREATE TABLE IF NOT EXISTS cancellations (key TEXT PRIMARY KEY);
    """)


def value(root, path):
    return (root.findtext('/'.join(NS + item for item in path.split('/'))) or '').strip()


def note_key(key):
    return bool(re.fullmatch(r'[0-9]{20}55[0-9]{22}', key))


def document(db, xml):
    root = ET.fromstring(xml)
    if root.tag in (NS + 'procEventoNFe', NS + 'resEvento'):
        event = root.find(NS + 'retEvento/' + NS + 'infEvento') if root.tag == NS + 'procEventoNFe' else root
        if event is not None:
            key = value(event, 'chNFe')
            accepted = root is event or value(event, 'cStat') in ('135', '155')
            if note_key(key) and accepted and value(event, 'tpEvento') in ('110111', '110112'):
                db.execute('INSERT OR IGNORE INTO cancellations VALUES (?)', (key,))
        return False

    if root.tag == NS + 'resNFe':
        key = value(root, 'chNFe')
        issuer_doc = value(root, 'CNPJ') or value(root, 'CPF')
        if issuer_doc == CNPJ:
            return False
        fields = (value(root, 'dhEmi'), value(root, 'xNome'), issuer_doc, value(root, 'vNF'))
        situation = {'1': 'Autorizada', '2': 'Denegada', '3': 'Cancelada'}[value(root, 'cSitNFe')]
        full_xml = None
    elif root.tag == NS + 'nfeProc':
        info = root.find(NS + 'NFe/' + NS + 'infNFe')
        if info is None or value(info, 'dest/CNPJ') != CNPJ:
            return False
        if value(info, 'ide/tpAmb') != ENVIRONMENT:
            raise ValueError('NF-e pertence a outro ambiente fiscal')
        key = info.attrib.get('Id', '').removeprefix('NFe')
        fields = (value(info, 'ide/dhEmi'), value(info, 'emit/xNome'),
                  value(info, 'emit/CNPJ') or value(info, 'emit/CPF'), value(info, 'total/ICMSTot/vNF'))
        situation = 'Denegada' if value(root, 'protNFe/infProt/cStat') in ('110', '301', '302') else 'Autorizada'
        full_xml = xml
    else:
        return False
    if not note_key(key):
        raise ValueError('Chave de acesso inválida no lote')
    issued, issuer, issuer_doc, amount = fields
    db.execute("""
        INSERT INTO notes VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(key) DO UPDATE SET
            issued=excluded.issued, issuer=excluded.issuer, issuer_doc=excluded.issuer_doc,
            amount=excluded.amount, xml=coalesce(excluded.xml, notes.xml),
            situation=CASE WHEN notes.situation='Cancelada' THEN notes.situation ELSE excluded.situation END
        WHERE excluded.xml IS NOT NULL OR notes.xml IS NULL OR excluded.situation='Cancelada'
    """, (key, date.fromisoformat(issued[:10]).isoformat(), issuer, issuer_doc,
          int(Decimal(amount) * 100), situation, full_xml))
    return True


def fetch_batch(nsu):
    context = ssl.create_default_context(cafile=os.environ.get('ENTRADAS_CA_FILE'))
    context.load_cert_chain(os.environ['ENTRADAS_CERT'], os.environ['ENTRADAS_KEY'])
    soap = f'''<soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/">
      <soap:Body><nfeDistDFInteresse xmlns="{WSDL}"><nfeDadosMsg>
        <distDFeInt xmlns="http://www.portalfiscal.inf.br/nfe" versao="1.01">
          <tpAmb>{ENVIRONMENT}</tpAmb><cUFAutor>51</cUFAutor><CNPJ>{CNPJ}</CNPJ>
          <distNSU><ultNSU>{nsu:015d}</ultNSU></distNSU>
        </distDFeInt>
      </nfeDadosMsg></nfeDistDFInteresse></soap:Body>
    </soap:Envelope>'''
    request = Request(SEFAZ, data=soap.encode(), headers={
        'Content-Type': 'text/xml; charset=utf-8',
        'SOAPAction': f'"{WSDL}/nfeDistDFInteresse"'
    })
    with urlopen(request, context=context, timeout=20) as response:
        root = ET.fromstring(response.read(30_000_000))
    result = root.find('.//' + NS + 'retDistDFeInt')
    if result is None or value(result, 'tpAmb') != ENVIRONMENT:
        raise ValueError('Resposta inesperada da SEFAZ')
    return result


def synchronize(db):
    db.execute('BEGIN IMMEDIATE')
    current = db.execute('SELECT * FROM cursor_dfe').fetchone()
    if current['next_sync'] > time.time():
        return 'Aguarde o intervalo de consulta da SEFAZ.'
    result = fetch_batch(current['nsu'])
    now = int(time.time())
    code = value(result, 'cStat')
    if code == '656':
        db.execute('UPDATE cursor_dfe SET last_sync=?, next_sync=?', (now, now + 3600))
        return 'A SEFAZ suspendeu temporariamente as consultas (656).'
    if code not in ('137', '138'):
        return f'SEFAZ {code}: {value(result, "xMotivo")}'
    nsu = max(current['nsu'], int(value(result, 'ultNSU')))
    maximum = max(nsu, int(value(result, 'maxNSU')))
    if code == '138' and nsu <= current['nsu']:
        raise ValueError('Lote da SEFAZ sem avanço no NSU')
    processed = 0
    for compressed in result.findall(NS + 'loteDistDFeInt/' + NS + 'docZip'):
        with gzip.GzipFile(fileobj=io.BytesIO(base64.b64decode(compressed.text))) as packet:
            xml = packet.read(10_000_001)
        if len(xml) > 10_000_000:
            raise ValueError('Documento fiscal excede o limite de tamanho')
        processed += document(db, xml)
    next_sync = now + 3600 if code == '137' or nsu >= maximum else 0
    db.execute('UPDATE cursor_dfe SET nsu=?, maximum=?, last_sync=?, next_sync=?', (nsu, maximum, now, next_sync))
    if processed:
        return f'NF-e processadas neste lote: {processed}.'
    return 'Nenhuma nova NF-e encontrada neste lote.'


def list_notes(db, params, message):
    query = params.get('query', '').strip()[:70]
    start = date.fromisoformat(params['from']).isoformat() if params.get('from') else ''
    end = date.fromisoformat(params['to']).isoformat() if params.get('to') else '9999-12-31'
    offset = min(1_000_000, max(0, int(params.get('offset', '0'))))
    pattern = '%' + query.replace('!', '!!').replace('%', '!%').replace('_', '!_') + '%'
    notes = db.execute("""
        SELECT notes.key, issued, issuer, amount, xml IS NOT NULL AS hasXml,
               CASE WHEN cancellations.key IS NOT NULL THEN 'Cancelada' ELSE situation END AS situation
        FROM notes LEFT JOIN cancellations ON cancellations.key=notes.key
        WHERE issued BETWEEN ? AND ?
          AND (?='' OR issuer LIKE ? ESCAPE '!' OR issuer_doc LIKE ? ESCAPE '!'
               OR notes.key LIKE ? ESCAPE '!' OR CAST(substr(notes.key, 26, 9) AS INTEGER)=?)
        ORDER BY issued DESC, notes.key DESC LIMIT ? OFFSET ?
    """, (start, end, query, pattern, pattern, pattern, int(query) if query.isascii() and query.isdecimal() and len(query) <= 9 else -1,
          PAGE_SIZE + 1, offset)).fetchall()
    rows = [dict(row, number=str(int(row['key'][25:34])), series=str(int(row['key'][22:25]))) for row in notes[:PAGE_SIZE]]
    state = db.execute('SELECT * FROM cursor_dfe').fetchone()
    return {'environment': ENVIRONMENT, 'notes': rows, 'more': len(notes) > PAGE_SIZE, 'message': message,
            'lastSync': state['last_sync'], 'nextSync': state['next_sync'], 'pending': state['nsu'] < state['maximum']}


class Handler(BaseHTTPRequestHandler):
    def send_payload(self, status, data, content_type='application/json; charset=utf-8'):
        self.send_response(status)
        self.send_header('Access-Control-Allow-Origin', ORIGIN)
        self.send_header('Cache-Control', 'no-store')
        self.send_header('X-Content-Type-Options', 'nosniff')
        if data:
            self.send_header('Content-Type', content_type)
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def send_json(self, status, data):
        self.send_payload(status, json.dumps(data, ensure_ascii=False).encode())

    def do_OPTIONS(self):
        if urlsplit(self.path).path != ROUTE:
            self.send_json(404, {'error': 'Rota fiscal inexistente.'})
            return
        self.send_response(204)
        self.send_header('Access-Control-Allow-Origin', ORIGIN)
        self.send_header('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
        self.send_header('Access-Control-Allow-Headers', 'Authorization')
        self.end_headers()

    def is_admin(self):
        authorization = self.headers.get('Authorization', '')
        if not authorization.startswith('Bearer '):
            return False
        try:
            request = Request(AUTH, headers={'Authorization': authorization, 'apikey': os.environ['SUPABASE_PUBLISHABLE_KEY']})
            with urlopen(request, timeout=8) as response:
                account = json.load(response)
            return account.get('app_metadata', {}).get('frigorifico_admin') is True
        except HTTPError as error:
            if error.code in (401, 403):
                return False
            raise

    def handle_entries(self, sync=False):
        url = urlsplit(self.path)
        if url.path != ROUTE:
            self.send_json(404, {'error': 'Rota fiscal inexistente.'})
            return
        try:
            if not self.is_admin():
                self.send_json(403, {'error': 'Acesso reservado à administração do FrigOvino.'})
                return
            params = {key: values[0] for key, values in parse_qs(url.query, max_num_fields=8).items()}
            with closing(connect()) as db:
                key = params.get('key')
                if key and not sync:
                    row = db.execute('SELECT xml FROM notes WHERE key=?', (key,)).fetchone()
                    if not row or row['xml'] is None:
                        self.send_json(404, {'error': 'XML completo indisponível.'})
                    else:
                        self.send_payload(200, row['xml'], 'application/xml')
                    return
                with db:
                    message = synchronize(db) if sync else ''
                self.send_json(200, list_notes(db, params, message))
        except sqlite3.OperationalError as error:
            if getattr(error, 'sqlite_errorcode', None) == sqlite3.SQLITE_BUSY:
                self.send_json(409, {'error': 'Já existe uma consulta SEFAZ em andamento.'})
            else:
                self.log_error('Falha no banco de entradas: %s', type(error).__name__)
                self.send_json(503, {'error': 'O banco de NF-e recebidas está indisponível.'})
        except (OSError, ValueError, ET.ParseError, ArithmeticError, KeyError, EOFError, zlib.error) as error:
            self.log_error('Falha no serviço de entradas: %s', type(error).__name__)
            self.send_json(503, {'error': 'Não foi possível consultar as NF-e recebidas. Verifique a integração fiscal.'})

    def do_GET(self):
        self.handle_entries()

    def do_POST(self):
        self.handle_entries(sync=True)

    def log_request(self, code='-', size='-'):
        self.log_message('%s %s', self.command, code)


if __name__ == '__main__':
    os.umask(0o077)
    with closing(connect()) as connection:
        initialize(connection)
    server = ThreadingHTTPServer(('127.0.0.1', PORT), Handler)
    server.serve_forever()
