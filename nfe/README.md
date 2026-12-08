# NF-e de teste no FrigOvino

O serviço recebe um XML fiscal de homologação vinculado à venda, valida o total e os itens, assina com o A1 e transmite ao autorizador da SEFAZ-MT. O XML com protocolo é salvo após a autorização e pode ser baixado na mesma venda. O endpoint de consulta usa a chave gravada antes da transmissão. Uma interrupção de rede mantém a nota pendente para consulta.

A venda é armazenada no navegador no sistema atual. O servidor confere o XML com os dados enviados pela tela e valida a sessão do administrador no Supabase. Use vendas de teste e um XML fiscal sem assinatura, versão 4.00, série e numeração de homologação, com os dados fiscais revisados. O módulo é restrito a NF-e de saída normal, modelo 55 em MT, e itens em kg. A geração fiscal automática a partir do cadastro e a emissão de DANFE são etapas posteriores.

## Servidor de homologação

Execute com Python 3.12 ou superior e instale as dependências em um ambiente virtual:

```sh
pip install -r requirements.txt
gunicorn --bind 127.0.0.1:8000 --timeout 45 'gateway:create_app()'
```

Execute a partir do diretório `nfe`. Configure HTTPS na frente do serviço e permita saída HTTPS para `homologacao.sefaz.mt.gov.br` e o projeto Supabase do FrigOvino. Monte os arquivos sensíveis fora do diretório publicado e do Git. Restrinja o acesso aos arquivos ao usuário do serviço.

| Variável | Configuração |
| --- | --- |
| `NFE_SITE_ORIGIN` | Origem exata do site, por exemplo `https://agricolalucas.github.io`. |
| `NFE_ISSUER_CNPJ` | CNPJ do estabelecimento emissor com 14 dígitos. |
| `NFE_A1_FILE` | Caminho do A1 em PKCS#12, montado como segredo. |
| `NFE_A1_PASSWORD_FILE` | Caminho de um arquivo secreto com a senha do A1. |
| `NFE_AUTHORIZATION_XSD` | Caminho local para `enviNFe_v4.00.xsd` no pacote oficial aplicável à homologação. Mantenha os demais XSDs do pacote no mesmo diretório. |
| `NFE_CA_BUNDLE` | Opcional. Caminho de uma cadeia de confiança CA aprovada pelo administrador do servidor, se necessária para validar o TLS da SEFAZ. |
| `NFE_SQLITE_PATH` | Caminho para SQLite em volume persistente com backup. Use a mesma base para todos os processos do serviço. |
| `SUPABASE_PUBLISHABLE_KEY` | Chave publicável do projeto FrigOvino. A validação de administrador utiliza `app_metadata.frigorifico_admin`. |

Depois de subir a instância de homologação, preencha o campo `content` da meta tag `frigovino-nfe-homologacao` em `index.html` com a URL HTTPS desse serviço. Na tela de Vendas, o administrador abre **Emitir NF-e**, seleciona o XML de teste e transmite. A consulta por chave é disponível para transmissões pendentes. Em caso de rejeição, o resultado fica gravado na venda de teste para revisão.

O servidor tem destino de homologação fixo e aceita apenas `tpAmb=2`. Teste com dados controlados antes de disponibilizar a integração aos administradores.
