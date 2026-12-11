# frigorifico-ovino
Sistema de controle de abate, estoque e financeiro do Frigorífico Ovino.

## Despesas / Entradas

A tela administrativa usa `GET /nfe/entradas` para listar NF-e e baixar XML pelo parâmetro `key`. O botão **Consultar SEFAZ** usa `POST` na mesma rota e busca um lote de documentos de produção por vez.

No servidor fiscal, execute `python3 nfe-entradas.py` (Python 3.11+) com estas variáveis de ambiente:

| Variável | Valor |
| --- | --- |
| `ENTRADAS_DB` | Caminho persistente e privado do banco SQLite de entradas. |
| `ENTRADAS_CERT` e `ENTRADAS_KEY` | Caminhos protegidos do certificado A1 autorizado para o CNPJ 05.745.731/0001-80 e da chave privada correspondente, em PEM. |
| `ENTRADAS_CA_FILE` | Arquivo PEM de autoridades confiáveis, quando necessário para a cadeia TLS da SEFAZ. Opcional. |
| `SUPABASE_PUBLISHABLE_KEY` | Chave publicável do projeto Supabase usado pelo login do sistema. |

No proxy HTTPS do servidor fiscal, encaminhe a rota exata `/nfe/entradas` para `http://127.0.0.1:8791/nfe/entradas`, preservando os parâmetros e o cabeçalho `Authorization`. Ao ativar o serviço, preencha a meta `frigovino-nfe-entradas` em `index.html` com a URL HTTPS completa da rota, usando o nome coberto pelo certificado TLS. Mantenha uma única sequência de NSU para o CNPJ em produção. O banco persiste o cursor e os XML recebidos. O serviço aguarda uma hora ao fim da distribuição ou após o código 656.

A SEFAZ pode entregar apenas o resumo até liberar o XML completo. A consulta não envia manifestação do destinatário.
