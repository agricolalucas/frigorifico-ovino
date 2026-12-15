(() => {
  'use strict';
  const $ = id => document.getElementById(id);
  const number = new Intl.NumberFormat('pt-BR',{minimumFractionDigits:3,maximumFractionDigits:3});
  const date = new Intl.DateTimeFormat('pt-BR',{dateStyle:'short',timeStyle:'medium',timeZone:'America/Cuiaba'});
  const weightText = grams => number.format(grams/1000)+' kg';
  const element = (tag,value) => Object.assign(document.createElement(tag),{textContent:value});

  function parseGrams(text) {
    if (!/^[+-]?\s*\d{1,6}(?:[,.]\d{1,3})?$/.test(text)) return null;
    return Math.round(Number(text.replace(/\s/g,'').replace(',','.'))*1000);
  }

  function serialGrams(line) {
    const match = line.trim().match(/^([+-]?\s*\d{1,6}(?:[,.]\d{1,3})?)\s*kg$/i);
    return match ? parseGrams(match[1]) : null;
  }

  let api;
  let port, reader, pending, lastLabel;
  let currentGrams = null;
  let firstSample = 0, lastSample = 0, samples = 0;
  let armed = false, saving = false, switching = false;
  let expiry;

  function scaleReady() {
    return currentGrams>0 && samples>=3 && lastSample-firstSample>=Number($('scaleStableSeconds').value)*1000 &&
      performance.now()-lastSample<=1600;
  }

  function renderControls() {
    $('scaleConnect').disabled = switching || saving || Boolean(pending);
    $('scaleConnect').textContent = port?'Desconectar balança':'Conectar balança USB';
    $('scaleManualField').hidden = Boolean(port);
    $('scaleAutomatic').disabled = !port || switching || saving || Boolean(pending);
    $('scaleBaud').disabled = Boolean(port) || switching;
    $('scaleProduct').disabled = saving || Boolean(pending) || $('scaleProduct').options.length<2;
    $('scaleManual').disabled = saving || Boolean(pending);
    $('scalePrint').disabled = saving || (!pending && (!$('scaleProduct').value || (port?!scaleReady():!(parseGrams($('scaleManual').value.trim())>0))));
    $('scalePrint').textContent = pending?'Tentar novamente':'Registrar e imprimir';
    $('scaleReprint').disabled = saving || !lastLabel;
    $('scaleTest').disabled = saving;
  }

  function resetReading() {
    clearTimeout(expiry);
    currentGrams = null;
    samples = 0;
    armed = false;
    $('scaleLiveWeight').textContent = '— kg';
    renderControls();
  }

  function receiveReading(grams) {
    const now = performance.now();
    if (grams===null || now-lastSample>1600) resetReading();
    if (grams===null) {
      $('scaleConnectionStatus').textContent = 'Formato da balança não reconhecido.';
      return;
    }
    if (grams!==currentGrams) {
      firstSample = now;
      samples = 0;
    }
    currentGrams = grams;
    lastSample = now;
    samples++;
    if (grams===0) armed = true;
    $('scaleLiveWeight').textContent = weightText(grams);
    $('scaleConnectionStatus').textContent = grams<0?'Confira o zero da balança.':scaleReady()?'Peso estável.':grams>0?'Aguardando estabilidade…':'Balança conectada.';
    clearTimeout(expiry);
    expiry = setTimeout(()=>{
      $('scaleConnectionStatus').textContent = 'Aguardando leituras da balança…';
      resetReading();
    },1600);
    renderControls();
    if (armed && !$('scale').hidden && $('scaleAutomatic').checked && !$('scalePrint').disabled && !pending) {
      armed = false;
      void registerWeight();
    }
  }

  async function readPort(device) {
    const decoder = new TextDecoder();
    let buffer = '';
    let discardFrame = false;
    const stream = device.readable.getReader();
    reader = stream;
    try {
      while (port===device) {
        const {value,done} = await stream.read();
        if (done) break;
        buffer += decoder.decode(value,{stream:true});
        const frames = buffer.split(/[\r\n]+/);
        buffer = frames.pop();
        for (const frame of frames) {
          if (!discardFrame && frame.trim()) receiveReading(serialGrams(frame));
          discardFrame = false;
        }
        if (buffer.length>256) {
          buffer = '';
          discardFrame = true;
          receiveReading(null);
        }
      }
    } catch {
      if (port===device) $('scaleFeedback').textContent = 'A conexão USB foi interrompida.';
    } finally {
      stream.releaseLock();
      reader = undefined;
      if (port===device) {
        port = undefined;
        await device.close().catch(()=>{});
      }
      $('scaleAutomatic').checked = false;
      $('scaleConnectionStatus').textContent = 'Balança desconectada.';
      resetReading();
    }
  }

  async function toggleConnection() {
    if (switching) return;
    const status = $('scaleConnectionStatus');
    if (!navigator.serial) {
      status.textContent = 'Para conexão USB em porta COM, use Chrome ou Edge no computador.';
      return;
    }
    switching = true;
    renderControls();
    try {
      if (port) {
        const device = port;
        port = undefined;
        await reader?.cancel();
        await device.close();
      } else {
        const device = await navigator.serial.requestPort();
        await device.open({baudRate:Number($('scaleBaud').value)});
        port = device;
        resetReading();
        status.textContent = 'Aguardando leituras da balança…';
        void readPort(device);
      }
    } catch (error) {
      if (error.name!=='NotFoundError') status.textContent = 'Não foi possível abrir a porta USB. Confira se ela está disponível no Windows.';
    } finally {
      switching = false;
      renderControls();
    }
  }

  function printLabel(label,{sample=false}={}) {
    if (!$('scaleLabelWidth').reportValidity() || !$('scaleLabelHeight').reportValidity()) return;
    const width = Number($('scaleLabelWidth').value);
    const height = Number($('scaleLabelHeight').value);
    const labelUrl = new URL(location.pathname,location.origin);
    labelUrl.searchParams.set('pesagem',label.id);
    const qr = window.qrcode(0,'M');
    qr.addData(labelUrl.href);
    qr.make();
    const body = element('main','');
    const details = element('div','');
    details.append(element('span',sample?'TESTE · FRIGOVINO':'FRIGOVINO'),
      element('strong',weightText(label.grams)),element('b',label.product),
      element('small',date.format(new Date(label.weighed_at))));
    const graphic = Object.assign(document.createElement('img'),{alt:'QR Code',src:qr.createDataURL(5,20)});
    body.append(details,graphic);
    const frame = document.createElement('iframe');
    frame.title = 'Etiqueta de pesagem';
    frame.style.cssText = 'position:fixed;left:-10000px;top:0;width:1px;height:1px;border:0';
    frame.srcdoc = '<!doctype html><html lang="pt-BR"><meta charset="utf-8"><title>Etiqueta de pesagem</title>'+
      '<style>@page{size:'+width+'mm '+height+'mm;margin:0}*{box-sizing:border-box}html,body{margin:0}body{font:9pt Arial;color:#000}'+
      'main{padding:2.5mm;display:grid;grid-template-columns:minmax(0,1fr) 25mm;gap:1mm;align-items:center;width:'+width+'mm;height:'+height+'mm}'+
      'span,small,strong,b{display:block;overflow-wrap:anywhere}strong{font-size:16pt;margin:1mm 0}b{line-height:1.1;display:-webkit-box;-webkit-box-orient:vertical;-webkit-line-clamp:2;overflow:hidden}'+
      'small{margin-top:1mm}img{width:25mm;height:25mm;image-rendering:pixelated}</style><body>'+body.outerHTML+'</body></html>';
    frame.addEventListener('load',()=>{
      const target = frame.contentWindow;
      target.addEventListener('afterprint',()=>frame.remove(),{once:true});
      target.focus();
      target.print();
      setTimeout(()=>frame.remove(),300000);
    },{once:true});
    $('scalePrintFrame')?.remove();
    frame.id = 'scalePrintFrame';
    document.body.append(frame);
  }

  async function registerWeight() {
    if (saving || !$('scaleForm').reportValidity()) return;
    const status = $('scaleFeedback');
    if (!pending) {
      const selected_product = $('scaleProduct').value;
      const grams = port && scaleReady()?currentGrams:(!port?parseGrams($('scaleManual').value.trim()):null);
      if (!selected_product || !(grams>0)) return;
      pending = {label_id:crypto.randomUUID(),selected_product,grams,weight_source:port?'serial':'manual'};
    }
    saving = true;
    armed = false;
    renderControls();
    try {
      lastLabel = await api.register(pending);
      pending = undefined;
      $('scaleManual').value = '';
      status.textContent = 'Pesagem registrada.';
      printLabel(lastLabel);
    } catch (error) {
      status.textContent = pending?'Não foi possível confirmar a gravação. Clique em Tentar novamente.':'Pesagem registrada. Use Reimprimir última etiqueta.';
    } finally {
      saving = false;
      renderControls();
    }
  }

  async function onView(visible) {
    if (!api) return;
    if (!visible) {
      $('scaleAutomatic').checked = false;
      return;
    }
    const select = $('scaleProduct');
    const status = $('scaleFeedback');
    try {
      const products = await api.products();
      if (pending || saving) return;
      const selected = select.value;
      const options = products.map(product=>Object.assign(element('option',[product.code,product.name].filter(Boolean).join(' · ')),{value:product.id}));
      select.replaceChildren(Object.assign(element('option','Selecione um produto'),{value:''}),...options);
      select.value = products.some(product=>product.id===selected)?selected:'';
      if (!products.length) status.textContent = 'Cadastre um produto para começar.';
    } catch {
      status.textContent = 'Não foi possível consultar o catálogo de produtos. Abra a aba novamente.';
    } finally {
      renderControls();
    }
  }

  async function openReceipt(id) {
    $('publicScaleLabel').hidden = false;
    const status = $('publicScaleStatus');
    if (id==='teste') {
      status.textContent = 'QR Code da etiqueta de teste.';
      return;
    }
    if (!/^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/i.test(id)) {
      status.textContent = 'Código de pesagem inválido.';
      return;
    }
    status.textContent = 'Consultando pesagem…';
    try {
      const label = await api.lookup(id);
      if (!label) {
        status.textContent = 'Pesagem não encontrada.';
        return;
      }
      $('publicScaleProduct').textContent = label.product;
      $('publicScaleWeight').textContent = weightText(label.grams);
      $('publicScaleCode').textContent = label.code || '—';
      $('publicScaleDate').textContent = date.format(new Date(label.weighed_at));
      $('publicScaleSource').textContent = label.source==='serial'?'Balança USB':'Peso manual';
      $('publicScaleDetails').hidden = false;
      status.textContent = '';
    } catch {
      status.textContent = 'Não foi possível consultar a pesagem. Atualize a página para tentar novamente.';
    }
  }

  function init(callbacks) {
    api = callbacks;
    $('scaleConnect').addEventListener('click',()=>void toggleConnection());
    $('scaleForm').addEventListener('submit',event=>{
      event.preventDefault();
      void registerWeight();
    });
    $('scaleForm').addEventListener('input',renderControls);
    $('scaleReprint').addEventListener('click',()=>printLabel(lastLabel));
    $('scaleTest').addEventListener('click',()=>printLabel({id:'teste',grams:12345,product:'Etiqueta de teste',weighed_at:new Date()},{sample:true}));
    $('scaleAutomatic').addEventListener('change',()=>{
      if ($('scaleAutomatic').checked) armed = currentGrams===0;
    });
  }

  window.FrigOvinoScale = {init,onView,openReceipt};
})();
