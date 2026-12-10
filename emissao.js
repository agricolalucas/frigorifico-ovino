/* Editor da NF-e. Os cálculos e a validação fiscal são executados pelo emissor. */
(() => {
  const make = (tag, content) => {
    const el = document.createElement(tag);
    if (content !== undefined) el.textContent = content;
    return el;
  };
  function normalizeNcm(value) {
    const digits = String(value ?? '').trim().replaceAll('.','');
    return /^[0-9]{8}$/.test(digits) ? digits : '';
  }
  const catalogName = value => String(value ?? '').trim().replace(/\s+/g,' ')
    .normalize('NFD').replace(/\p{M}/gu,'').toLocaleLowerCase('pt-BR');

  function fillCatalog(form, items, products) {
    const sections = form.querySelectorAll('[data-fiscal-group="item"]');
    items.forEach((item,index)=>{
      const candidates = item.product_id ? products.filter(product=>String(product.id)===String(item.product_id))
        : item.code ? products.filter(product=>String(product.code)===String(item.code))
        : products.filter(product=>catalogName(product.name)===catalogName(item.product) && catalogName(product.unit)==='kg');
      if (candidates.length!==1) return;
      const product = candidates[0];
      const fields = {codigo:product.code,ncm:normalizeNcm(product.ncm)};
      for (const [name,value] of Object.entries(fields)) {
        const input = sections[index].querySelector('[name="'+name+'"]');
        if (!value || input.value || input.dataset.edited) continue;
        input.value = value;
        if (name==='ncm') input.parentElement.append(Object.assign(make('small','Do cadastro do produto'),{className:'fiscalCatalogNote'}));
      }
    });
  }

  const field = (name, label, opts = {}) => ({name, label, ...opts});
  const decimal = (name, label) => field(name, label, {decimal:true});
  const address = [
    field('logradouro','Logradouro',{required:true}), field('numeroEndereco','Número',{required:true}),
    field('complemento','Complemento'), field('bairro','Bairro',{required:true}),
    field('municipio','Município em MT',{required:true}), field('codigoMunicipio','Código IBGE do município',{pattern:'51[0-9]{5}',required:true}),
    field('cep','CEP (8 dígitos)',{pattern:'[0-9]{8}',required:true}), field('fone','Telefone (só números)')
  ];
  const choices = (name,label,options) => field(name,label,{options,required:true});

  function group(parent, name, title, fields, values = {}) {
    const section = make('fieldset');
    section.dataset.fiscalGroup = name;
    section.append(make('legend',title));
    const layout = make('div');
    layout.className = 'fields';
    for (const def of fields) {
      if (def.heading) {
        const label = make('h4',def.heading);
        label.className = 'fiscalItemHeading';
        layout.append(label);
        continue;
      }
      const wrap = make('label',def.label);
      wrap.className = 'field';
      const input = make(def.options ? 'select' : 'input');
      input.name = def.name;
      input.required = Boolean(def.required);
      if (def.options) {
        input.add(new Option('Selecione',''));
        for (const [id, text] of def.options) input.add(new Option(text,id));
      } else {
        if (def.pattern) input.pattern = def.pattern;
        if (def.decimal) {
          input.inputMode = 'decimal';
          input.pattern = '[0-9]{1,11}([.,][0-9]{1,4})?';
        }
        if (def.type) input.type = def.type;
        input.autocomplete = 'off';
      }
      input.value = values[def.name] ?? '';
      wrap.append(input);
      if (input.name==='ncm' && input.value) wrap.append(Object.assign(make('small','Do cadastro do produto'),{className:'fiscalCatalogNote'}));
      if (input.name==='ncm' || input.name==='codigo') input.addEventListener('input',()=>{
        input.dataset.edited = 'true';
        wrap.querySelector('.fiscalCatalogNote')?.remove();
      });
      layout.append(wrap);
    }
    section.append(layout);
    parent.append(section);
    return section;
  }

  function readGroup(section) {
    return Object.fromEntries(Array.from(section.querySelectorAll('input,select'))
      .filter(el=>!el.disabled).map(el=>[el.name,el.value.trim()]));
  }

  function fiscalFields(sale,form) {
    const editor = form.querySelector('[data-fiscal-editor]');
    editor.replaceChildren();
    const customer = sale.fiscalCustomer || {};
    const addressBook = customer.details || customer;
    group(editor,'main','Identificação da nota',[
      field('serie','Série da homologação',{required:true,pattern:'[0-9]{1,3}'}),
      field('numero','Número da NF-e de teste',{required:true,pattern:'[1-9][0-9]{0,8}'}),
      field('natureza','Natureza da operação',{required:true}),
      choices('consumidorFinal','Consumidor final',[['0','Não'],['1','Sim']]),
      choices('presenca','Indicador de presença',[['0','Não se aplica'],['1','Presencial'],['2','Internet'],['3','Teleatendimento'],['5','Presencial fora do estabelecimento'],['9','Outros']]),
      field('emitente','Razão social do emitente',{required:true}),
      field('ieEmitente','Inscrição estadual do emitente',{required:true,pattern:'[0-9]{2,14}'}),
      choices('crt','Regime tributário (CRT)',[['1','1 · Simples Nacional'],['2','2 · Simples, excesso de sublimite'],['3','3 · Regime normal'],['4','4 · MEI']]),
      choices('indicadorIE','Contribuinte do ICMS',[['1','1 · Contribuinte'],['2','2 · Isento'],['9','9 · Não contribuinte']]),
      field('ieDestinatario','Inscrição estadual do destinatário'),
      field('emailDestinatario','E-mail do destinatário',{type:'email'}),
      field('observacoes','Informações complementares')
    ],{emitente:'FRIGOVINO LTDA',ieEmitente:'00132229463',
       ieDestinatario:addressBook.ie||addressBook.stateRegistration||'',emailDestinatario:customer.email||''});
    group(editor,'enderecoEmitente','Endereço do emitente',address,{
      logradouro:'AREA RURAL',numeroEndereco:'S/N',bairro:'A. RURAL L. DO RIO VERDE',
      municipio:'LUCAS DO RIO VERDE',codigoMunicipio:'5105259',cep:'78467899'
    });
    group(editor,'enderecoDestinatario','Endereço do destinatário',address,{
      logradouro:addressBook.street||'',numeroEndereco:addressBook.number||'',complemento:addressBook.extra||'',
      bairro:addressBook.district||'',municipio:addressBook.city||'',codigoMunicipio:addressBook.cityCode||'',
      cep:String(addressBook.zip||'').replace(/\D/g,''),fone:String(customer.phone||'').replace(/\D/g,'')
    });
    for (const [index, item] of sale.items.entries()) {
      const section = group(editor,'item',`Item ${index+1} · ${item.product}`,[
        field('codigo','Código do produto',{required:true}), field('ncm','NCM',{required:true,pattern:'[0-9]{8}'}),
        field('cest','CEST (quando aplicável)',{pattern:'[0-9]{7}'}),
        field('gtin','GTIN ou SEM GTIN',{required:true}),
        field('cfop','CFOP',{required:true,pattern:'5[0-9]{3}'}),
        {heading:'ICMS e substituição tributária'},
        field('cst','Origem + CST ou CSOSN',{required:true,pattern:'[0-8][0-9]{2,3}'}),
        field('modalidadeBC','Modalidade da BC ICMS (0–3)',{pattern:'[0-3]'}),
        decimal('baseICMS','Base ICMS'),decimal('reducaoICMS','Redução BC ICMS (%)'),decimal('aliquotaICMS','ICMS (%)'),
        field('modalidadeST','Modalidade da BC ST (0–6)',{pattern:'[0-6]'}),
        decimal('mvaST','MVA ST (%)'),decimal('reducaoST','Redução BC ST (%)'),decimal('baseST','Base ICMS ST'),
        decimal('aliquotaST','ICMS ST (%)'),decimal('valorST','ICMS ST a recolher'),
        decimal('baseSTRetida','Base ST retida'),decimal('aliquotaSTRetida','ST retida (%)'),decimal('icmsSubstituto','ICMS do substituto'),decimal('icmsSTRetido','ICMS ST retido'),
        {heading:'IPI, PIS e COFINS'},
        field('cstIPI','CST do IPI (se aplicável)'),field('enquadramentoIPI','Enquadramento do IPI'),
        decimal('baseIPI','Base IPI'),decimal('aliquotaIPI','IPI (%)'),
        field('cstPIS','CST do PIS',{required:true}),decimal('basePIS','Base PIS'),decimal('aliquotaPIS','PIS (%)'),
        field('cstCOFINS','CST da COFINS',{required:true}),decimal('baseCOFINS','Base COFINS'),decimal('aliquotaCOFINS','COFINS (%)'),
        {heading:'Valores adicionais do item'},
        decimal('frete','Frete'),decimal('seguro','Seguro'),decimal('desconto','Desconto'),decimal('outrasDespesas','Outras despesas')
      ],{codigo:item.code||'',ncm:normalizeNcm(item.ncm)});
      const amounts = make('p',`${(item.weight/1000).toLocaleString('pt-BR')} kg · Subtotal ${(item.total/100).toLocaleString('pt-BR',{style:'currency',currency:'BRL'})}`);
      amounts.className = 'fiscalItemAmounts';
      section.insertBefore(amounts,section.children[1]);
      editor.insertBefore(section,editor.querySelector('[data-fiscal-group="enderecoEmitente"]'));
      const controls = Object.fromEntries(Array.from(section.querySelectorAll('input')).map(el=>[el.name,el]));
      const toggle = (names, visible, required=false)=>{
        for (const name of names) {
          controls[name].closest('label').hidden = !visible;
          controls[name].disabled = !visible;
          controls[name].required = visible && required;
        }
      };
      const sync = ()=>{
        const code = controls.cst.value.slice(1);
        toggle(['modalidadeBC','baseICMS','aliquotaICMS'],['00','20','70'].includes(code),true);
        toggle(['reducaoICMS'],['20','70'].includes(code),true);
        toggle(['modalidadeST','baseST','aliquotaST','valorST'],code==='70',true);
        toggle(['mvaST','reducaoST'],code==='70');
        toggle(['baseSTRetida','aliquotaSTRetida','icmsSubstituto','icmsSTRetido'],code==='60',true);
        toggle(['enquadramentoIPI'],Boolean(controls.cstIPI.value),true);
        toggle(['baseIPI','aliquotaIPI'],controls.cstIPI.value==='50',true);
        for(const tax of ['PIS','COFINS']){
          toggle(['base'+tax,'aliquota'+tax],['01','02'].includes(controls['cst'+tax].value),true);
        }
      };
      section.addEventListener('input',sync);
      sync();
    }
    group(editor,'frete','Frete e transporte',[
      choices('modalidadeFrete','Frete por conta',[['0','Emitente'],['1','Destinatário'],['2','Terceiros'],['3','Próprio do emitente'],['4','Próprio do destinatário'],['9','Sem transporte']]),
      field('placa','Placa'),field('ufPlaca','UF do veículo'),field('antt','Registro ANTT')
    ]);
    group(editor,'transportador','Transportador (se aplicável)',[
      field('documento','CPF ou CNPJ'),field('nome','Razão social'),field('ie','Inscrição estadual'),
      field('endereco','Endereço'),field('municipio','Município'),field('uf','UF')
    ]);
    group(editor,'volumes','Volumes',[
      field('quantidade','Quantidade'),field('especie','Espécie'),field('marca','Marca'),
      field('numeracao','Numeração'),decimal('pesoLiquido','Peso líquido (kg)'),decimal('pesoBruto','Peso bruto (kg)')
    ],{pesoLiquido:(sale.items.reduce((sum,item)=>sum+item.weight,0)/1000).toFixed(3)});
    const billing=group(editor,'cobranca','Pagamento e fatura',[
      choices('pagamento','Forma de pagamento',[['01','Dinheiro'],['02','Cheque'],['05','Crédito loja'],['15','Boleto'],['16','Depósito'],['17','PIX'],['18','Transferência'],['19','Fidelidade'],['90','Sem pagamento']]),
      field('fatura','Número da fatura (para duplicatas)')
    ]);
    const add=make('button','+ Adicionar duplicata');
    add.type='button';
    add.addEventListener('click',()=>addDuplicate(billing));
    billing.append(add);
    for(const term of sale.fiscalInstallments || []) if(term.due) addDuplicate(billing,term);
  }

  function addDuplicate(parent, term={}) {
    const duplicate = group(parent,'duplicata','Duplicata',[
      field('vencimento','Vencimento',{type:'date',required:true}),
      field('valor','Valor da parcela',{decimal:true,required:true})
    ],{vencimento:term.due,valor:term.amount});
    const remove=make('button','Remover duplicata');
    remove.type='button';
    remove.addEventListener('click',()=>{duplicate.remove();parent.dispatchEvent(new Event('input',{bubbles:true}));});
    duplicate.append(remove);
    parent.dispatchEvent(new Event('input',{bubbles:true}));
  }

  function collect(form) {
    const take = name => Array.from(form.querySelectorAll(`[data-fiscal-group="${name}"]`),readGroup);
    return {...take('main')[0],...take('frete')[0],...take('cobranca')[0],
      enderecoEmitente:take('enderecoEmitente')[0],enderecoDestinatario:take('enderecoDestinatario')[0],
      transportador:take('transportador')[0],volumes:take('volumes')[0],
      items:take('item'),duplicatas:take('duplicata')};
  }

  window.FrigOvinoFiscal = {mount:fiscalFields,collect,fillCatalog,normalizeNcm};
})();
