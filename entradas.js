window.FrigOvinoEntradas = {
  mount({ endpoint, session, dateLabel, formatMoney, saveOrderFile }) {
    const element = id => document.getElementById(id);
    const ledger = element('expenseLedger');
    const entries = element('expenseEntries');
    const ledgerTab = element('showExpenseLedger');
    const entriesTab = element('showExpenseEntries');
    const form = element('expenseEntriesFilters');
    const sync = element('syncExpenseEntries');
    const more = element('expenseEntriesMore');
    const status = element('expenseEntriesStatus');
    const rows = element('expenseEntriesRows');
    let filters = new URLSearchParams();
    let offset = 0;
    let busy = false;
    let cooldown;

    async function request(params, method, account) {
      const url = new URL(endpoint);
      if (url.protocol !== 'https:' || url.username || url.password) {
        throw new Error('Endereço do serviço fiscal inválido.');
      }
      url.search = params.toString();
      let response;
      try {
        response = await fetch(url, {
          method, redirect:'error', cache:'no-store', signal:AbortSignal.timeout(40000),
          headers:{ Authorization:'Bearer ' + account.token }
        });
      } catch {
        throw new Error('O serviço fiscal de entradas está indisponível.');
      }
      if (!response.ok) {
        const result = await response.json().catch(() => null);
        throw new Error(result?.error || 'O serviço fiscal de entradas está indisponível.');
      }
      return response;
    }

    function setTabs(showEntries) {
      ledger.hidden = showEntries;
      entries.hidden = !showEntries;
      ledgerTab.setAttribute('aria-pressed', String(!showEntries));
      entriesTab.setAttribute('aria-pressed', String(showEntries));
    }

    function showNotes(notes) {
      const fragment = document.createDocumentFragment();
      for (const note of notes) {
        const row = document.createElement('tr');
        const values = [
          dateLabel(note.issued), note.number + ' / ' + note.series, note.issuer,
          note.key, formatMoney(note.amount), note.situation
        ];
        for (const value of values) row.insertCell().textContent = value;
        row.cells[4].className = 'num';
        const file = row.insertCell();
        if (note.hasXml) {
          const button = document.createElement('button');
          button.type = 'button';
          button.textContent = 'Baixar XML';
          button.dataset.entryXml = note.key;
          file.append(button);
        } else {
          file.textContent = 'Resumo';
        }
        fragment.append(row);
      }
      rows.append(fragment);
    }

    async function load({ synchronize = false, append = false } = {}) {
      const account = session();
      if (busy || account?.role !== 'admin') return;
      busy = true;
      clearTimeout(cooldown);
      sync.disabled = more.disabled = form.querySelector('button').disabled = true;
      if (!append && !synchronize) {
        rows.replaceChildren();
        more.hidden = true;
      }
      status.textContent = synchronize ? 'Consultando a SEFAZ…' : 'Carregando NF-e recebidas…';
      let nextSync = 0;
      try {
        const params = new URLSearchParams(filters);
        params.set('offset', append ? offset : 0);
        const response = await request(params, synchronize ? 'POST' : 'GET', account);
        const result = await response.json();
        if (session() !== account) return;
        if (!append) rows.replaceChildren();
        showNotes(result.notes);
        offset = (append ? offset : 0) + result.notes.length;
        more.hidden = !result.more;
        nextSync = result.nextSync * 1000;
        status.textContent = [
          result.message,
          result.lastSync && 'Última consulta: ' + new Date(result.lastSync * 1000).toLocaleString('pt-BR') + '.',
          nextSync > Date.now() && 'Próxima consulta a partir de ' + new Date(nextSync).toLocaleTimeString('pt-BR') + '.',
          !offset && 'Nenhuma NF-e encontrada.'
        ].filter(Boolean).join(' ');
        sync.textContent = result.pending ? 'Buscar próximo lote' : 'Consultar SEFAZ';
      } catch (error) {
        if (session() === account) status.textContent = error.message;
      } finally {
        busy = false;
        more.disabled = form.querySelector('button').disabled = false;
        const waiting = nextSync - Date.now();
        sync.disabled = waiting > 0;
        if (waiting > 0) cooldown = setTimeout(() => { sync.disabled = false; }, waiting);
      }
    }

    ledgerTab.addEventListener('click', () => setTabs(false));
    entriesTab.addEventListener('click', () => {
      setTabs(true);
      if (endpoint) {
        void load();
      } else {
        status.textContent = 'A consulta depende da ativação do serviço fiscal de produção.';
        for (const field of form.querySelectorAll('input:not([readonly]), button')) field.disabled = true;
      }
    });
    form.addEventListener('submit', event => {
      event.preventDefault();
      if (busy) return;
      const data = new FormData(form);
      if (data.get('from') && data.get('to') && data.get('from') > data.get('to')) {
        status.textContent = 'A data final deve ser igual ou posterior à data inicial.';
        return;
      }
      filters = new URLSearchParams(data);
      void load();
    });
    sync.addEventListener('click', () => void load({ synchronize:true }));
    more.addEventListener('click', () => void load({ append:true }));
    rows.addEventListener('click', async event => {
      const button = event.target.closest('[data-entry-xml]');
      const account = session();
      if (!button || account?.role !== 'admin') return;
      const key = button.dataset.entryXml;
      button.disabled = true;
      try {
        const response = await request(new URLSearchParams({ key }), 'GET', account);
        const file = await response.blob();
        if (session() === account) saveOrderFile(file, 'NF-e-' + key + '.xml', 'application/xml');
      } catch (error) {
        if (session() === account) status.textContent = error.message;
      } finally {
        button.disabled = false;
      }
    });
  }
};
