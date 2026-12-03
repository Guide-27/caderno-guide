/* ═══════════════════════════════════════════════════════════════════════
   CABEÇALHO COMPARTILHADO DO PAINEL DO ARQUITETO
   Fonte única: inclua <div id="admin-header"></div> + este script em cada
   página do painel. Ele injeta o CSS e a barra, destaca em dourado a aba
   atual e carrega nome + contadores (notificações e atendimento) sozinho.
   Em páginas mistas (comunidade) só aparece para arquitetos.
   Recolhível: <script src="/admin-header.js" data-collapsible="true"></script>
   ═══════════════════════════════════════════════════════════════════════ */
(function () {
  var SUPABASE_URL = 'https://fkbvwcppbjlodtnjrmbw.supabase.co';
  var SUPABASE_ANON_KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImZrYnZ3Y3BwYmpsb2R0bmpybWJ3Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3Nzk4MDk2OTAsImV4cCI6MjA5NTM4NTY5MH0.yjO-PxGPgQrV6dVYK8OjkaaKQWfaVbTrpnl_1qCSjB8';
  var DONOS = ['lucas_montre@hotmail.com', 'lucas.2002louenco@gmail.com'];
  var LOGO = '/assets/logo-guide.svg';

  var thisScript = document.currentScript;
  var COLLAPSIBLE = (window.ADMIN_HEADER_RECOLHIVEL === true) ||
                    (thisScript && thisScript.dataset.collapsible === 'true');
  // páginas com barra de ferramentas própria (ex.: editor de projeto) mantêm a barra; o cabeçalho fica acima dela
  var KEEP_TOPBAR = thisScript && thisScript.dataset.keepTopbar === 'true';

  // path atual, sem .html e sem barra final
  function norm(p) { return (p || '/').replace(/\.html$/i, '').replace(/\/+$/, '') || '/'; }
  var PATH = norm(location.pathname);

  // itens de atalho (dono = só para os donos da plataforma)
  var ITENS = [
    { id:'notificacoes', label:'Notificações', icon:'🔔', href:'/admin-dono#notificacoes', dono:true, badge:'notif' },
    { id:'administracao', label:'Administração', href:'/admin-dono', dono:true, match:['/admin-dono'] },
    { id:'atendimento',  label:'Atendimento',  href:'/admin-atendimento', match:['/admin-atendimento'], badge:'atend' },
    { id:'comunidade',   label:'Comunidade',   href:'/comunidade', match:['/comunidade'] },
    { id:'fornecedores', label:'Fornecedores', href:'/admin-fornecedores', match:['/admin-fornecedores'] },
  ];

  function ativo(it) { return (it.match || []).some(function (m) { return PATH === norm(m); }); }

  function injetarCSS() {
    if (document.getElementById('ahdr-css')) return;
    var css = [
      ".ahdr{position:fixed;top:24px;left:28px;right:28px;height:60px;display:flex;align-items:center;justify-content:space-between;gap:12px;padding:0 18px 0 22px;background:rgba(255,255,255,0.06);backdrop-filter:blur(32px) saturate(160%);-webkit-backdrop-filter:blur(32px) saturate(160%);border:1px solid rgba(255,255,255,0.1);border-radius:28px;box-shadow:0 1px 0 rgba(255,255,255,0.07) inset,0 18px 44px rgba(0,0,0,0.45);z-index:400;font-family:'Outfit',sans-serif;transition:transform .35s cubic-bezier(.16,1,.3,1),opacity .3s;}",
      ".ahdr-left{display:flex;align-items:center;gap:12px;flex-shrink:0;}",
      ".ahdr-logo{display:flex;align-items:center;gap:10px;text-decoration:none;cursor:pointer;}",
      ".ahdr-logo img{height:28px;width:auto;display:block;}",
      ".ahdr-badge{font-size:9px;color:var(--gold,#C9A227);letter-spacing:.12em;text-transform:uppercase;padding:3px 9px;border:1px solid var(--border,rgba(201,162,39,.14));border-radius:6px;background:var(--gold-dim,rgba(201,162,39,.08));white-space:nowrap;}",
      ".ahdr-nav{display:flex;align-items:center;gap:9px;flex-wrap:nowrap;overflow-x:auto;scrollbar-width:none;justify-content:flex-end;}",
      ".ahdr-nav::-webkit-scrollbar{display:none;}",
      ".ahdr-user{font-size:11px;color:var(--muted,#9a968d);letter-spacing:.06em;margin-right:4px;white-space:nowrap;}",
      ".ahdr-btn{position:relative;background:transparent;border:1px solid var(--border2,rgba(255,255,255,.06));border-radius:12px;padding:7px 14px;font-size:11px;color:var(--muted,#9a968d);cursor:pointer;font-family:'Outfit',sans-serif;transition:all .2s;letter-spacing:.06em;text-transform:uppercase;display:inline-flex;align-items:center;gap:7px;text-decoration:none;white-space:nowrap;}",
      ".ahdr-btn:hover{color:var(--gold,#C9A227);border-color:var(--border,rgba(201,162,39,.3));}",
      ".ahdr-btn.ativo{color:var(--gold-light,#e2b93b);border-color:var(--gold,#C9A227);background:var(--gold-dim,rgba(201,162,39,.1));box-shadow:0 0 0 1px var(--gold-mid,rgba(201,162,39,.22));font-weight:600;}",
      ".ahdr-bn{display:inline-flex;align-items:center;justify-content:center;min-width:17px;height:17px;padding:0 5px;background:#e06b6b;color:#fff;border-radius:999px;font-size:10px;font-weight:700;}",
      ".ahdr-toggle{background:transparent;border:1px solid var(--border2,rgba(255,255,255,.08));border-radius:10px;width:30px;height:30px;color:var(--muted,#9a968d);cursor:pointer;flex-shrink:0;align-items:center;justify-content:center;font-size:15px;display:none;}",
      ".ahdr.ahdr-collapsible .ahdr-toggle{display:inline-flex;}",
      ".ahdr.ahdr-collapsed{transform:translateY(-150%);opacity:0;pointer-events:none;}",
      ".ahdr-fab{position:fixed;top:18px;left:28px;z-index:401;display:none;align-items:center;gap:8px;background:rgba(20,20,24,.92);backdrop-filter:blur(20px);-webkit-backdrop-filter:blur(20px);border:1px solid var(--border,rgba(201,162,39,.3));border-radius:999px;padding:9px 15px;color:var(--gold-light,#e2b93b);cursor:pointer;font-family:'Outfit',sans-serif;font-size:11px;letter-spacing:.08em;text-transform:uppercase;box-shadow:0 10px 30px rgba(0,0,0,.45);}",
      ".ahdr-fab.vis{display:inline-flex;}",
      "@media(max-width:760px){.ahdr{left:12px;right:12px;padding:0 10px 0 14px;}.ahdr-user{display:none;}.ahdr-btn{padding:6px 10px;font-size:10px;}.ahdr-fab{left:12px;}}"
    ].join('');
    var st = document.createElement('style'); st.id = 'ahdr-css'; st.textContent = css; document.head.appendChild(st);
  }

  function montar(isDono, nome, counts) {
    // esconde o cabeçalho antigo da página (todas as páginas de topo usam .top-bar);
    // páginas com barra própria (KEEP_TOPBAR) a mantêm — o CSS da página a reposiciona abaixo
    if (!KEEP_TOPBAR) { try { document.querySelectorAll('.top-bar').forEach(function (e) { e.style.display = 'none'; }); } catch (e) {} }
    var mount = document.getElementById('admin-header');
    if (!mount) { mount = document.createElement('div'); mount.id = 'admin-header'; document.body.insertBefore(mount, document.body.firstChild); }

    var itens = ITENS.filter(function (it) { return !it.dono || isDono; });
    var botoes = itens.map(function (it) {
      var cls = 'ahdr-btn' + (ativo(it) ? ' ativo' : '');
      var ic = it.icon ? (it.icon + ' ') : '';
      var bn = '';
      if (it.badge && counts[it.badge] > 0) bn = '<span class="ahdr-bn">' + counts[it.badge] + '</span>';
      return '<a class="' + cls + '" href="' + it.href + '">' + ic + it.label + bn + '</a>';
    }).join('');

    var toggle = COLLAPSIBLE ? '<button class="ahdr-toggle" id="ahdr-toggle" title="Recolher">⌃</button>' : '';
    var userTxt = nome ? ('<span class="ahdr-user">' + nome + '</span>') : '';

    mount.innerHTML =
      '<div class="ahdr' + (COLLAPSIBLE ? ' ahdr-collapsible' : '') + '" id="ahdr-bar">' +
        '<div class="ahdr-left">' +
          '<a class="ahdr-logo" href="/admin-projetos"><img src="' + LOGO + '" alt="Guide"><span class="ahdr-badge">Painel</span></a>' +
        '</div>' +
        '<div class="ahdr-nav">' + userTxt + botoes +
          '<button class="ahdr-btn ahdr-sair" id="ahdr-sair">Sair</button>' + toggle +
        '</div>' +
      '</div>' +
      (COLLAPSIBLE ? '<button class="ahdr-fab" id="ahdr-fab">☰ Painel</button>' : '');

    document.getElementById('ahdr-sair').addEventListener('click', function () {
      try { _sb().auth.signOut(); } catch (e) {}
      location.href = '/admin';
    });

    if (COLLAPSIBLE) {
      var bar = document.getElementById('ahdr-bar');
      var fab = document.getElementById('ahdr-fab');
      function setCol(col) {
        bar.classList.toggle('ahdr-collapsed', col);
        fab.classList.toggle('vis', col);
        try { localStorage.setItem('ahdr_recolhido', col ? '1' : '0'); } catch (e) {}
      }
      document.getElementById('ahdr-toggle').addEventListener('click', function () { setCol(true); });
      fab.addEventListener('click', function () { setCol(false); });
      var inicial = true; // na comunidade começa recolhido para não cobrir o conteúdo
      try { var s = localStorage.getItem('ahdr_recolhido'); if (s === '0') inicial = false; } catch (e) {}
      setCol(inicial);
    }
  }

  var _client = null;
  function _sb() {
    if (_client) return _client;
    if (window.supabase && window.supabase.createClient) _client = window.supabase.createClient(SUPABASE_URL, SUPABASE_ANON_KEY);
    return _client;
  }

  async function iniciar() {
    injetarCSS();
    var sb = _sb();
    if (!sb) return; // sem biblioteca Supabase, não há como validar sessão
    var ses;
    try { ses = (await sb.auth.getSession()).data.session; } catch (e) { return; }
    if (!ses) return; // sem sessão: a própria página cuida do redirect
    var email = (ses.user.email || '').toLowerCase();

    // só arquitetos veem o cabeçalho (importante na comunidade, que é mista)
    var isDono = DONOS.indexOf(email) !== -1;
    var nome = '';
    try {
      var arq = (await sb.from('arquitetos').select('nome').eq('email', email).maybeSingle()).data;
      if (arq) nome = (arq.nome || '').split(' ')[0];
      else if (!isDono) return; // não é arquiteto nem dono → não mostra
    } catch (e) { if (!isDono) return; }

    montar(isDono, nome, {});            // mostra já, sem esperar contadores
    carregarContadores(sb, isDono);
  }

  async function carregarContadores(sb, isDono) {
    var counts = {};
    try {
      var a = await sb.from('chat_conversas').select('*', { count: 'exact', head: true }).eq('status', 'pendente');
      if (typeof a.count === 'number') counts.atend = a.count;
    } catch (e) {}
    if (isDono) {
      try {
        var n = await sb.from('solicitacoes').select('*', { count: 'exact', head: true }).eq('status', 'aberta');
        if (typeof n.count === 'number') counts.notif = n.count;
      } catch (e) {}
    }
    // atualiza só os badges, sem remontar
    [['atend','atendimento'],['notif','notificacoes']].forEach(function (p) {
      if (!counts[p[0]]) return;
      var a = document.querySelector('.ahdr-btn[href*="' + (p[1]==='atendimento'?'admin-atendimento':'admin-dono#notificacoes') + '"]');
      if (a && !a.querySelector('.ahdr-bn')) { var s = document.createElement('span'); s.className = 'ahdr-bn'; s.textContent = counts[p[0]]; a.appendChild(s); }
    });
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', iniciar);
  else iniciar();
})();
