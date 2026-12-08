"""FrigOvino's NF-e model 55 gateway. This process only uses MT homologation."""

import base64
from collections import Counter
from contextlib import closing
from decimal import Decimal, InvalidOperation
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import secrets
import sqlite3
import ssl
import tempfile
from urllib.request import Request, urlopen

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding, rsa
from cryptography.hazmat.primitives.serialization import pkcs12
from lxml import etree as xml

NFE = "http://www.portalfiscal.inf.br/nfe"
DS = "http://www.w3.org/2000/09/xmldsig#"
C14N = "http://www.w3.org/TR/2001/REC-xml-c14n-20010315"
SOAP = "http://www.w3.org/2003/05/soap-envelope"
HOST = "homologacao.sefaz.mt.gov.br"
AUTH_USER = "https://zueiatlyevcawqomkjht.supabase.co/auth/v1/user"
MAX_BODY = 700_000
AUTHORIZATION = ("NFeAutorizacao4", "nfeAutorizacaoLote", "retEnviNFe")
CONSULTATION = ("NFeConsultaProtocolo4", "nfeConsultaNF", "retConsSitNFe")


class UserError(Exception):
    def __init__(self, message, status="400 Bad Request"):
        super().__init__(message)
        self.status = status


def name(namespace, local):
    return f"{{{namespace}}}{local}"


def child(parent, local, value=None, **attributes):
    node = xml.SubElement(parent, name(NFE, local), **attributes)
    node.text = value
    return node


def parse(raw):
    try:
        doc = xml.fromstring(raw, xml.XMLParser(resolve_entities=False, no_network=True))
    except xml.XMLSyntaxError as error:
        raise UserError("O XML está malformado.") from error
    if doc.getroottree().docinfo.doctype:
        raise UserError("O XML deve estar sem declaração DTD.")
    return doc


def value(node, path):
    return node.findtext(path, default="", namespaces={"n": NFE})


def exact_units(raw, scale):
    try:
        amount = Decimal(raw) * scale
        if not amount.is_finite() or not 0 < amount <= 10**12 or amount != amount.to_integral_value():
            raise ValueError()
        return int(amount)
    except (InvalidOperation, TypeError, ValueError) as error:
        raise UserError("Peso ou valor inválido no XML.") from error


def draft(raw, sale, issuer):
    note = parse(raw)
    info = note.find(name(NFE, "infNFe"))
    if (note.tag != name(NFE, "NFe") or len(note) != 1 or info is None
            or info.get("versao") != "4.00"):
        raise UserError("Selecione um XML NF-e 4.00 sem assinatura e sem protocolo.")
    expected = {"cUF": "51", "mod": "55", "tpAmb": "2", "tpEmis": "1",
                "tpNF": "1", "finNFe": "1"}
    if any(value(info, f"n:ide/n:{field}") != expected_value for field, expected_value in expected.items()):
        raise UserError("O XML precisa ser de saída normal, modelo 55, em homologação de Mato Grosso.")
    if value(info, "n:emit/n:CNPJ") != issuer:
        raise UserError("O emitente do XML diverge do CNPJ configurado.")
    identifier = info.get("Id", "")
    if not re.fullmatch(r"NFe51\d{42}", identifier) or identifier[9:23] != issuer or identifier[23:25] != "55":
        raise UserError("A chave da NF-e não corresponde ao emitente de MT e ao modelo 55.")
    destination = value(info, "n:dest/n:CNPJ") or value(info, "n:dest/n:CPF")
    if destination != sale.get("destination") or not re.fullmatch(r"\d{11}|\d{14}", destination):
        raise UserError("O CPF ou CNPJ do XML diverge do cadastro da venda.")
    total = exact_units(value(info, "n:total/n:ICMSTot/n:vNF"), 100)
    if type(sale.get("total")) is not int or total != sale["total"]:
        raise UserError("O total do XML diverge do total da venda.")
    items = sale.get("items")
    if not isinstance(items, list) or not items or any(
        not isinstance(item, dict) or any(type(item.get(key)) is not int for key in ("weight", "total"))
        for item in items
    ):
        raise UserError("A venda está sem itens válidos.")
    products = info.findall("n:det/n:prod", {"n": NFE})
    if any(value(prod, "n:uCom").upper() != "KG" for prod in products):
        raise UserError("Os itens precisam estar em quilogramas para comparar com a venda.")
    source_items = Counter((item["weight"], item["total"]) for item in items)
    fiscal_items = Counter((exact_units(value(prod, "n:qCom"), 1000),
                            exact_units(value(prod, "n:vProd"), 100)) for prod in products)
    if source_items != fiscal_items:
        raise UserError("Os pesos e subtotais dos itens do XML divergem da venda.")
    # The test environment requires its standard recipient name.
    recipient = info.find("n:dest/n:xNome", {"n": NFE})
    if recipient is None:
        raise UserError("O XML está sem o nome do destinatário.")
    recipient.text = "NF-E EMITIDA EM AMBIENTE DE HOMOLOGACAO - SEM VALOR FISCAL"
    return note, identifier[3:]


def canonical(node):
    return xml.tostring(node, method="c14n", with_comments=False)


def sign(note, key, certificate):
    info = note.find(name(NFE, "infNFe"))
    digest = base64.b64encode(hashlib.sha1(canonical(info)).digest()).decode()
    signature = xml.SubElement(note, name(DS, "Signature"), nsmap={None: DS})

    def add(parent, local, text=None, **attributes):
        node = xml.SubElement(parent, name(DS, local), **attributes)
        node.text = text
        return node

    signed_info = add(signature, "SignedInfo")
    add(signed_info, "CanonicalizationMethod", Algorithm=C14N)
    add(signed_info, "SignatureMethod", Algorithm=DS + "rsa-sha1")
    reference = add(signed_info, "Reference", URI="#" + info.get("Id"))
    transforms = add(reference, "Transforms")
    add(transforms, "Transform", Algorithm=DS + "enveloped-signature")
    add(transforms, "Transform", Algorithm=C14N)
    add(reference, "DigestMethod", Algorithm=DS + "sha1")
    add(reference, "DigestValue", digest)
    # XMLDSig for NF-e specifies RSA-SHA1. TLS uses the platform's modern defaults.
    signed = key.sign(canonical(signed_info), padding.PKCS1v15(), hashes.SHA1())
    add(signature, "SignatureValue", base64.b64encode(signed).decode())
    key_info = add(signature, "KeyInfo")
    data = add(key_info, "X509Data")
    add(data, "X509Certificate", base64.b64encode(certificate.public_bytes(serialization.Encoding.DER)).decode())
    return xml.tostring(note, encoding="UTF-8")


def soap(service, payload, context):
    endpoint, action_name, response_name = service
    namespace = f"{NFE}/wsdl/{endpoint}"
    action = f"{namespace}/{action_name}"
    envelope = (
        f'<soap:Envelope xmlns:soap="{SOAP}"><soap:Body><nfeDadosMsg xmlns="{namespace}">'.encode()
        + payload + b"</nfeDadosMsg></soap:Body></soap:Envelope>"
    )
    with closing(http.client.HTTPSConnection(HOST, timeout=25, context=context)) as conn:
        conn.request("POST", f"/nfews/v2/services/{endpoint}", envelope,
                     {"Content-Type": f'application/soap+xml; charset=utf-8; action="{action}"'})
        response = conn.getresponse()
        raw = response.read(MAX_BODY + 1)
        if response.status != 200 or len(raw) > MAX_BODY:
            raise OSError("Resposta SOAP indisponível")
    document = parse(raw)
    result = document.find(f".//{name(NFE, response_name)}")
    if result is None or value(result, "n:tpAmb") != "2":
        raise OSError("Resposta inesperada da SEFAZ")
    return result


class Gateway:
    def __init__(self):
        self.origin = os.environ["NFE_SITE_ORIGIN"].rstrip("/")
        self.issuer = os.environ["NFE_ISSUER_CNPJ"]
        self.db_path = os.environ["NFE_SQLITE_PATH"]
        self.apikey = os.environ["SUPABASE_PUBLISHABLE_KEY"]
        password = Path(os.environ["NFE_A1_PASSWORD_FILE"]).read_bytes().rstrip(b"\r\n")
        pfx = Path(os.environ["NFE_A1_FILE"]).read_bytes()
        self.key, self.certificate, chain = pkcs12.load_key_and_certificates(pfx, password)
        if not isinstance(self.key, rsa.RSAPrivateKey) or self.certificate is None:
            raise ValueError("O A1 precisa conter um certificado com chave RSA.")
        self.tls = ssl.create_default_context(cafile=os.environ.get("NFE_CA_BUNDLE") or None)
        with tempfile.TemporaryDirectory() as temp:
            cert = Path(temp, "certificate.pem")
            key = Path(temp, "key.pem")
            cert.write_bytes(b"".join(item.public_bytes(serialization.Encoding.PEM)
                                      for item in (self.certificate, *(chain or []))))
            key.write_bytes(self.key.private_bytes(serialization.Encoding.PEM,
                                                  serialization.PrivateFormat.PKCS8,
                                                  serialization.NoEncryption()))
            key.chmod(0o600)
            self.tls.load_cert_chain(cert, key)
        self.schema = xml.XMLSchema(xml.parse(os.environ["NFE_AUTHORIZATION_XSD"]))
        with closing(self.db()) as db, db:
            db.execute("""CREATE TABLE IF NOT EXISTS notes (
                sale TEXT PRIMARY KEY, access_key TEXT NOT NULL UNIQUE,
                signed BLOB NOT NULL, authorized BLOB,
                state TEXT NOT NULL, code TEXT, reason TEXT, protocol TEXT
            )""")

    def db(self):
        db = sqlite3.connect(self.db_path, timeout=10)
        db.row_factory = sqlite3.Row
        return db

    def verify_admin(self, authorization):
        if not re.fullmatch(r"Bearer [\w.\-]+", authorization):
            raise UserError("Entre novamente no FrigOvino.", "401 Unauthorized")
        request = Request(AUTH_USER, headers={"Authorization": authorization, "apikey": self.apikey})
        try:
            with urlopen(request, timeout=8) as response:
                account = json.load(response)
        except OSError as error:
            raise UserError("Não foi possível validar a sessão.", "401 Unauthorized") from error
        if account.get("app_metadata", {}).get("frigorifico_admin") is not True:
            raise UserError("Somente administradores podem emitir NF-e.", "403 Forbidden")

    def lookup(self, sale_id):
        with closing(self.db()) as db:
            return db.execute("SELECT * FROM notes WHERE sale = ?", (sale_id,)).fetchone()

    def issue(self, sale_id, sale, raw):
        note, key = draft(raw, sale, self.issuer)
        signed = sign(note, self.key, self.certificate)
        lot = xml.Element(name(NFE, "enviNFe"), nsmap={None: NFE}, versao="4.00")
        child(lot, "idLote", str(secrets.randbelow(10**15 - 1) + 1))
        child(lot, "indSinc", "1")
        lot.append(parse(signed))
        # libxml can change namespace prefixes when inserting a document into a lot.
        # Verify the serialized NF-e still has the canonical form that was signed.
        _, _, nested_note = parse(xml.tostring(lot))
        nested_digest = base64.b64encode(hashlib.sha1(canonical(nested_note[0])).digest()).decode()
        if nested_digest != nested_note.findtext(f".//{name(DS, 'DigestValue')}"):
            raise UserError("O XML usa namespaces incompatíveis com a assinatura do lote.")
        if not self.schema.validate(lot):
            raise UserError("O XML não atende ao esquema fiscal de homologação configurado.")
        with closing(self.db()) as db, db:
            try:
                db.execute("INSERT INTO notes(sale, access_key, signed, state) VALUES(?,?,?,'pending')",
                           (sale_id, key, signed))
            except sqlite3.IntegrityError as error:
                raise UserError("Já existe uma transmissão para esta venda ou chave. Consulte o retorno.",
                                "409 Conflict") from error
        try:
            result = soap(AUTHORIZATION, xml.tostring(lot), self.tls)
            return self.save_result(sale_id, result, issuing=True)
        except (OSError, ValueError, UserError, http.client.HTTPException):
            return self.lookup(sale_id)

    def consult(self, sale_id):
        row = self.lookup(sale_id)
        if row is None or row["state"] != "pending":
            return row
        query = xml.Element(name(NFE, "consSitNFe"), nsmap={None: NFE}, versao="4.00")
        child(query, "tpAmb", "2")
        child(query, "xServ", "CONSULTAR")
        child(query, "chNFe", row["access_key"])
        try:
            result = soap(CONSULTATION, xml.tostring(query), self.tls)
            return self.save_result(sale_id, result, issuing=False)
        except (OSError, ValueError, UserError, http.client.HTTPException):
            return row

    def save_result(self, sale_id, result, issuing):
        row = self.lookup(sale_id)
        protocol = result.find(name(NFE, "protNFe"))
        info = protocol.find(name(NFE, "infProt")) if protocol is not None else None
        state, authorized, number = "pending", None, None
        code, reason = value(result, "n:cStat"), value(result, "n:xMotivo")
        if info is not None and value(info, "n:chNFe") == row["access_key"] and value(info, "n:tpAmb") == "2":
            code, reason = value(info, "n:cStat"), value(info, "n:xMotivo")
            number = value(info, "n:nProt")
            if code in ("100", "150") and number and value(result, "n:cStat") in ("100", "104", "150"):
                note = parse(row["signed"])
                digest = note.findtext(f".//{name(DS, 'DigestValue')}")
                if value(info, "n:digVal") == digest:
                    processed = xml.Element(name(NFE, "nfeProc"), nsmap={None: NFE}, versao="4.00")
                    processed.append(note)
                    processed.append(protocol)
                    authorized = xml.tostring(processed, encoding="UTF-8", xml_declaration=True)
                    state = "authorized"
            elif issuing and re.fullmatch(r"[2-9]\d\d", code) and code not in ("204", "539", "999"):
                state = "rejected"
        with closing(self.db()) as db, db:
            db.execute("""UPDATE notes SET authorized=?, state=?, code=?, reason=?, protocol=?
                          WHERE sale=? AND state='pending'""", (authorized, state, code, reason, number, sale_id))
        return self.lookup(sale_id)

    def __call__(self, env, respond):
        headers = [("Cache-Control", "no-store"), ("Vary", "Origin")]
        if env.get("HTTP_ORIGIN") == self.origin:
            headers += [("Access-Control-Allow-Origin", self.origin),
                        ("Access-Control-Allow-Headers", "Authorization, Content-Type"),
                        ("Access-Control-Allow-Methods", "OPTIONS, POST")]
        method, path = env["REQUEST_METHOD"], env["PATH_INFO"]
        status, mime = "200 OK", "application/json; charset=utf-8"
        try:
            if method == "OPTIONS":
                respond("204 No Content", headers)
                return [b""]
            if method != "POST" or path not in ("/status", "/emitir", "/consultar", "/xml"):
                raise UserError("Rota indisponível.", "404 Not Found")
            self.verify_admin(env.get("HTTP_AUTHORIZATION", ""))
            length = int(env.get("CONTENT_LENGTH") or "0")
            if not 0 < length <= MAX_BODY:
                raise UserError("Tamanho da solicitação inválido.", "413 Payload Too Large")
            data = json.loads(env["wsgi.input"].read(length))
            sale_id = data.get("saleId", "") if isinstance(data, dict) else ""
            if not isinstance(sale_id, str) or not re.fullmatch(r"[A-Za-z0-9_.:-]{1,100}", sale_id):
                raise UserError("Venda inválida.")
            if path == "/emitir":
                if not isinstance(data.get("xml"), str) or not isinstance(data.get("sale"), dict):
                    raise UserError("Informe o XML fiscal e os dados da venda.")
                row = self.issue(sale_id, data["sale"], data["xml"].encode())
            else:
                row = self.consult(sale_id) if path == "/consultar" else self.lookup(sale_id)
            if path == "/xml":
                if row is None or row["state"] != "authorized":
                    raise UserError("O XML autorizado ainda está indisponível.", "404 Not Found")
                mime, body = "application/xml", row["authorized"]
                headers.append(("Content-Disposition", f'attachment; filename="{row["access_key"]}-homologacao.xml"'))
            else:
                body = json.dumps({field: row[field] for field in ("state", "access_key", "protocol", "code", "reason")}
                                  if row else {"state": "new"}).encode()
        except UserError as error:
            status, body = error.status, json.dumps({"error": str(error)}).encode()
        except (ValueError, TypeError, RecursionError):
            status, body = "400 Bad Request", b'{"error":"Solicitacao invalida."}'
        respond(status, headers + [("Content-Type", mime)])
        return [body]


def create_app():
    # Files and database are supplied by the service supervisor, outside the repository.
    os.umask(0o077)
    return Gateway()
