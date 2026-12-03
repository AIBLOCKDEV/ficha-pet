(() => {
  const TOKEN_KEY = 'fp_admin_token';
  const EMAIL_KEY = 'fp_admin_email';

  const CATEGORY_LABELS = {
    feature_request: 'Nueva función',
    bug: 'Problema / Bug',
    clinical_workflow: 'Flujo clínico',
    ux: 'Diseño / UX',
    other: 'Otro',
  };

  const STATUS_LABELS = {
    open: 'Abierto',
    in_review: 'En revisión',
    resolved: 'Resuelto',
    closed: 'Cerrado',
  };

  let state = {
    tab: 'overview',
    tickets: [],
    selectedTicketId: null,
    users: [],
    selectedUserId: null,
    selectedUserDetail: null,
  };

  function el(tag, attrs = {}, text = '') {
    const node = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs)) {
      if (k === 'class') node.className = v;
      else if (k === 'type') node.type = v;
      else if (k === 'value') node.value = v;
      else node.setAttribute(k, v);
    }
    if (text) node.textContent = text;
    return node;
  }

  function clear(node) {
    while (node.firstChild) node.removeChild(node.firstChild);
  }

  function showToast(msg, isError = false) {
    const toast = document.getElementById('global-toast');
    toast.textContent = msg;
    toast.className = isError ? 'alert' : 'toast';
    toast.classList.remove('hidden');
    setTimeout(() => toast.classList.add('hidden'), 4000);
  }

  function getToken() {
    return sessionStorage.getItem(TOKEN_KEY) || '';
  }

  async function api(url, opts = {}) {
    const headers = { 'Content-Type': 'application/json', ...(opts.headers || {}) };
    const tok = getToken();
    if (tok) headers.Authorization = `Bearer ${tok}`;
    const res = await fetch(url, { ...opts, headers });
    if (res.status === 401 && url !== '/api/admin/login') {
      logout();
      throw new Error('Sesión expirada');
    }
    const contentType = res.headers.get('content-type') || '';
    if (!contentType.includes('application/json')) {
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      return res;
    }
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || `HTTP ${res.status}`);
    return data;
  }

  function logout() {
    sessionStorage.removeItem(TOKEN_KEY);
    sessionStorage.removeItem(EMAIL_KEY);
    state = {
      tab: 'overview',
      tickets: [],
      selectedTicketId: null,
      users: [],
      selectedUserId: null,
      selectedUserDetail: null,
    };
    const pw = document.getElementById('login-password');
    if (pw) pw.value = '';
    const tDetail = document.getElementById('ticket-detail');
    if (tDetail) {
      clear(tDetail);
      tDetail.appendChild(
        el('p', { class: 'muted' }, 'Selecciona una solicitud para revisarla, responder al usuario o etiquetarla para producto/IA.')
      );
    }
    const uDetail = document.getElementById('user-detail');
    if (uDetail) {
      clear(uDetail);
      uDetail.appendChild(
        el('p', { class: 'muted' }, 'Selecciona una cuenta para ver sus datos, mascotas vinculadas, editar su perfil o restablecer contraseña.')
      );
    }
    document.getElementById('app-view').classList.add('hidden');
    document.getElementById('login-view').classList.remove('hidden');
  }

  function statusPill(status) {
    const cls =
      status === 'resolved' || status === 'closed'
        ? 'pill pill-ok'
        : status === 'in_review'
        ? 'pill pill-warn'
        : 'pill pill-danger';
    return el('span', { class: cls }, STATUS_LABELS[status] || status);
  }

  async function loadOverview() {
    const data = await api('/api/admin/overview');
    const s = data.stats;
    const grid = document.getElementById('kpi-grid');
    clear(grid);
    const items = [
      ['Total Usuarios', s.totalUsers],
      ['Veterinarios', s.totalVets],
      ['Dueños', s.totalOwners],
      ['Mascotas', s.totalPets],
      ['Récipes Activos', s.activePrescriptions],
      ['Tickets Abiertos', s.openTickets],
      ['Errores Telemetría', s.telemetryErrors],
    ];
    for (const [label, value] of items) {
      const card = el('div', { class: 'kpi-card' });
      card.appendChild(el('div', { class: 'kpi-value' }, String(value)));
      card.appendChild(el('div', { class: 'kpi-label' }, label));
      grid.appendChild(card);
    }

    const list = document.getElementById('recent-tickets-list');
    clear(list);
    if (!data.recentTickets.length) {
      list.appendChild(el('p', { class: 'muted' }, 'No hay solicitudes registradas todavía.'));
      return;
    }
    for (const t of data.recentTickets) {
      const btn = el('button', { class: 'list-item', type: 'button' });
      const top = el('div', { class: 'row-between' });
      top.appendChild(el('strong', {}, t.title));
      top.appendChild(statusPill(t.status));
      btn.appendChild(top);
      btn.appendChild(
        el(
          'div',
          { class: 'muted' },
          `${t.userRole === 'vet' ? 'Veterinario' : 'Dueño'} · ${t.userName || 'Anónimo'} · ${CATEGORY_LABELS[t.category] || t.category}`
        )
      );
      btn.addEventListener('click', () => {
        state.selectedTicketId = t.id;
        switchTab('tickets');
      });
      list.appendChild(btn);
    }
  }

  async function loadTickets() {
    const params = new URLSearchParams();
    const q = document.getElementById('ticket-q').value.trim();
    const status = document.getElementById('ticket-status').value;
    const category = document.getElementById('ticket-category').value;
    const role = document.getElementById('ticket-role').value;
    if (q) params.set('q', q);
    if (status) params.set('status', status);
    if (category) params.set('category', category);
    if (role) params.set('role', role);

    const data = await api(`/api/admin/tickets?${params.toString()}`);
    state.tickets = data.tickets;
    renderTicketsList();
  }

  function renderTicketsList() {
    const list = document.getElementById('tickets-list');
    clear(list);
    if (!state.tickets.length) {
      list.appendChild(el('p', { class: 'muted' }, 'No hay solicitudes que coincidan con el filtro.'));
      return;
    }
    for (const t of state.tickets) {
      const item = el(
        'button',
        {
          type: 'button',
          class: `list-item ${state.selectedTicketId === t.id ? 'selected' : ''}`,
        }
      );
      const top = el('div', { class: 'row-between' });
      top.appendChild(el('strong', {}, t.title));
      top.appendChild(statusPill(t.status));
      item.appendChild(top);
      item.appendChild(
        el(
          'div',
          { class: 'muted' },
          `${t.userRole === 'vet' ? 'Vet' : 'Dueño'}: ${t.userName || 'Cuenta eliminada'} · ${CATEGORY_LABELS[t.category] || t.category} · ${new Date(t.createdAt).toLocaleString()}`
        )
      );
      item.addEventListener('click', () => {
        state.selectedTicketId = t.id;
        renderTicketsList();
        renderTicketDetail(t);
      });
      list.appendChild(item);
      if (state.selectedTicketId === t.id) {
        renderTicketDetail(t);
      }
    }
  }

  function renderTicketDetail(t) {
    const pane = document.getElementById('ticket-detail');
    clear(pane);
    pane.className = 'card detail-pane stack';

    pane.appendChild(el('h3', { class: 'm-0' }, t.title));
    pane.appendChild(
      el(
        'div',
        { class: 'muted' },
        `${t.userRole === 'vet' ? 'Veterinario' : 'Dueño'} · ${t.userName || 'Cuenta eliminada'} (${t.userEmail || 'sin correo'}) · ${t.platform || 'plataforma N/D'} ${t.appVersion || ''}`
      )
    );
    pane.appendChild(el('p', {}, t.description));

    const form = el('form', { class: 'stack' });
    const statusSel = el('select');
    for (const [val, label] of Object.entries(STATUS_LABELS)) {
      const opt = el('option', { value: val }, label);
      if (t.status === val) opt.selected = true;
      statusSel.appendChild(opt);
    }
    const prioSel = el('select');
    for (const [val, label] of [
      ['low', 'Baja'],
      ['normal', 'Normal'],
      ['high', 'Alta'],
      ['urgent', 'Urgente'],
    ]) {
      const opt = el('option', { value: val }, label);
      if (t.priority === val) opt.selected = true;
      prioSel.appendChild(opt);
    }
    const replyArea = el('textarea');
    replyArea.value = t.adminReply || '';
    const notesArea = el('textarea');
    notesArea.value = t.adminNotes || '';
    const tagsInput = el('input', { type: 'text', placeholder: 'recetas, qr, notificaciones' });
    tagsInput.value = (t.tags || []).join(', ');

    const addField = (label, ctrl) => {
      const wrap = el('label', { class: 'field' });
      wrap.appendChild(el('span', {}, label));
      wrap.appendChild(ctrl);
      form.appendChild(wrap);
    };
    addField('Estado', statusSel);
    addField('Prioridad', prioSel);
    addField('Respuesta visible para el usuario en la app', replyArea);
    addField('Notas internas del equipo (privadas)', notesArea);
    addField('Etiquetas para análisis / IA (separadas por coma)', tagsInput);

    const saveBtn = el('button', { type: 'submit', class: 'btn btn-primary' }, 'Guardar y responder');
    form.appendChild(saveBtn);
    form.addEventListener('submit', async (ev) => {
      ev.preventDefault();
      try {
        const res = await api(`/api/admin/tickets/${encodeURIComponent(t.id)}`, {
          method: 'PATCH',
          body: JSON.stringify({
            status: statusSel.value,
            priority: prioSel.value,
            adminReply: replyArea.value,
            adminNotes: notesArea.value,
            tags: tagsInput.value.split(',').map((s) => s.trim()).filter(Boolean),
          }),
        });
        showToast('Solicitud actualizada');
        await loadTickets();
        renderTicketDetail(res.ticket);
      } catch (err) {
        showToast(err.message, true);
      }
    });
    pane.appendChild(form);
  }

  async function loadUsers() {
    const params = new URLSearchParams();
    const q = document.getElementById('user-q').value.trim();
    const role = document.getElementById('user-role').value;
    if (q) params.set('q', q);
    if (role) params.set('role', role);
    const data = await api(`/api/admin/users?${params.toString()}`);
    state.users = data.users;
    renderUsersList();
  }

  function renderUsersList() {
    const list = document.getElementById('users-list');
    clear(list);
    if (!state.users.length) {
      list.appendChild(el('p', { class: 'muted' }, 'No hay usuarios que coincidan.'));
      return;
    }
    for (const u of state.users) {
      const item = el('button', {
        type: 'button',
        class: `list-item ${state.selectedUserId === u.id ? 'selected' : ''}`,
      });
      const top = el('div', { class: 'row-between' });
      top.appendChild(el('strong', {}, `${u.name} (${u.email})`));
      const badge = el(
        'span',
        { class: u.isSuspended ? 'pill pill-danger' : 'pill pill-muted' },
        u.isSuspended ? 'Suspendido' : u.role === 'vet' ? 'Veterinario' : 'Dueño'
      );
      top.appendChild(badge);
      item.appendChild(top);
      item.appendChild(
        el(
          'div',
          { class: 'muted' },
          `${u.clinicName ? `Clínica: ${u.clinicName} · ` : ''}Mascotas propias: ${u.ownedPetsCount} · Pacientes vinculados: ${u.linkedPetsCount}`
        )
      );
      item.addEventListener('click', () =>
        loadUserDetail(u.id).catch((err) => showToast(err.message, true))
      );
      list.appendChild(item);
    }
  }

  async function loadUserDetail(userId) {
    state.selectedUserId = userId;
    renderUsersList();
    const detail = await api(`/api/admin/users/${encodeURIComponent(userId)}`);
    state.selectedUserDetail = detail;
    renderUserDetail(detail);
  }

  function renderUserDetail(detail) {
    const pane = document.getElementById('user-detail');
    clear(pane);
    pane.className = 'card detail-pane stack';
    const u = detail.user;

    pane.appendChild(el('h3', { class: 'm-0' }, `${u.name} · ${u.email}`));
    const form = el('form', { class: 'stack' });
    const nameIn = el('input', { type: 'text' });
    nameIn.value = u.name;
    const phoneIn = el('input', { type: 'text' });
    phoneIn.value = u.phone || '';
    const roleSel = el('select');
    for (const [val, label] of [
      ['owner', 'Dueño / Cliente'],
      ['vet', 'Veterinario'],
    ]) {
      const opt = el('option', { value: val }, label);
      if (u.role === val) opt.selected = true;
      roleSel.appendChild(opt);
    }
    const clinicIn = el('input', { type: 'text' });
    clinicIn.value = u.clinicName || '';
    const suspCb = el('input', { type: 'checkbox' });
    suspCb.checked = !!u.isSuspended;

    const addField = (label, ctrl) => {
      const wrap = el('label', { class: 'field' });
      wrap.appendChild(el('span', {}, label));
      wrap.appendChild(ctrl);
      form.appendChild(wrap);
    };
    addField('Nombre', nameIn);
    addField('Teléfono', phoneIn);
    addField('Rol', roleSel);
    addField('Clínica (veterinarios)', clinicIn);

    const suspRow = el('label', { class: 'inline-controls' });
    suspRow.appendChild(suspCb);
    suspRow.appendChild(el('span', {}, 'Cuenta suspendida (bloquea acceso a la app)'));
    form.appendChild(suspRow);

    const actions = el('div', { class: 'inline-controls' });
    const saveBtn = el('button', { type: 'submit', class: 'btn btn-primary' }, 'Guardar cambios');
    const resetBtn = el('button', { type: 'button', class: 'btn btn-danger' }, 'Generar contraseña temporal');
    actions.appendChild(saveBtn);
    actions.appendChild(resetBtn);
    form.appendChild(actions);

    const tempPassBox = el('div', { class: 'code-box hidden' });
    pane.appendChild(form);
    pane.appendChild(tempPassBox);

    form.addEventListener('submit', async (ev) => {
      ev.preventDefault();
      try {
        await api(`/api/admin/users/${encodeURIComponent(u.id)}`, {
          method: 'PATCH',
          body: JSON.stringify({
            name: nameIn.value,
            phone: phoneIn.value,
            role: roleSel.value,
            clinicName: clinicIn.value,
            isSuspended: suspCb.checked,
          }),
        });
        showToast('Perfil actualizado');
        await loadUsers();
        await loadUserDetail(u.id);
      } catch (err) {
        showToast(err.message, true);
      }
    });

    resetBtn.addEventListener('click', async () => {
      try {
        const res = await api(`/api/admin/users/${encodeURIComponent(u.id)}/reset-password`, {
          method: 'POST',
          body: '{}',
        });
        tempPassBox.textContent = `Contraseña temporal (compártela con ${res.email}): ${res.temporaryPassword}`;
        tempPassBox.classList.remove('hidden');
        showToast('Contraseña temporal generada');
      } catch (err) {
        showToast(err.message, true);
      }
    });

    pane.appendChild(el('h4', { class: 'mt-8' }, `Mascotas y vínculos (${detail.pets.length})`));
    if (!detail.pets.length) {
      pane.appendChild(el('p', { class: 'muted' }, 'Sin mascotas asociadas.'));
    } else {
      for (const p of detail.pets) {
        const card = el('div', { class: 'list-item' });
        const row = el('div', { class: 'row-between' });
        row.appendChild(
          el(
            'div',
            {},
            `${p.name || 'Sin nombre'} (${p.type || 'N/D'} · ${p.shareCode}) — ${p.ownerId === u.id ? 'Dueño' : 'Paciente vinculado'}`
          )
        );
        if (p.ownerId !== u.id) {
          const unlinkBtn = el('button', { type: 'button', class: 'btn btn-danger' }, 'Desvincular');
          unlinkBtn.addEventListener('click', async () => {
            try {
              await api(`/api/admin/pets/${p.id}/vets/${encodeURIComponent(u.id)}`, {
                method: 'DELETE',
              });
              showToast('Vínculo vet-paciente eliminado');
              await loadUserDetail(u.id);
            } catch (err) {
              showToast(err.message, true);
            }
          });
          row.appendChild(unlinkBtn);
        }
        card.appendChild(row);
        pane.appendChild(card);
      }
    }
  }

  async function loadTelemetry() {
    const params = new URLSearchParams();
    const level = document.getElementById('tel-level').value;
    const source = document.getElementById('tel-source').value;
    if (level) params.set('level', level);
    if (source) params.set('source', source);
    const data = await api(`/api/admin/telemetry?${params.toString()}`);

    const list = document.getElementById('telemetry-list');
    clear(list);
    if (!data.events.length) {
      list.appendChild(el('p', { class: 'muted' }, 'Sin errores registrados.'));
      return;
    }
    for (const ev of data.events) {
      const box = el('div', { class: 'list-item' });
      const top = el('div', { class: 'row-between' });
      top.appendChild(el('strong', {}, `${ev.errorType || 'Evento'}: ${ev.message}`));
      top.appendChild(
        el(
          'span',
          { class: ev.level === 'fatal' || ev.level === 'error' ? 'pill pill-danger' : 'pill pill-warn' },
          `${ev.source} · ${ev.level}`
        )
      );
      box.appendChild(top);
      box.appendChild(
        el(
          'div',
          { class: 'muted' },
          `${ev.route || '-'} · rol=${ev.userRole || '-'} · ${ev.platform || '-'} ${ev.appVersion || ''} · ${new Date(ev.createdAt).toLocaleString()}`
        )
      );
      if (ev.stackExcerpt) {
        box.appendChild(el('pre', { class: 'code-box mt-8' }, ev.stackExcerpt));
      }
      list.appendChild(box);
    }
  }

  async function downloadDataset(type, format) {
    try {
      const res = await fetch(
        `/api/admin/export/ai-dataset?type=${encodeURIComponent(type)}&format=${encodeURIComponent(format)}`,
        { headers: { Authorization: `Bearer ${getToken()}` } }
      );
      if (res.status === 401) return logout();
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const blob = await res.blob();
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `fichapet_ai_${type}.${format}`;
      document.body.appendChild(a);
      a.click();
      a.remove();
      URL.revokeObjectURL(url);
      showToast(`Dataset ${type}.${format} descargado`);
    } catch (err) {
      showToast(err.message, true);
    }
  }

  function switchTab(name) {
    state.tab = name;
    for (const btn of document.querySelectorAll('.tab')) {
      btn.classList.toggle('active', btn.dataset.tab === name);
    }
    for (const panel of document.querySelectorAll('.tab-panel')) {
      panel.classList.toggle('hidden', panel.id !== `tab-${name}`);
    }
    refreshActiveTab().catch((err) => showToast(err.message, true));
  }

  async function refreshActiveTab() {
    if (state.tab === 'overview') return loadOverview();
    if (state.tab === 'tickets') return loadTickets();
    if (state.tab === 'users') return loadUsers();
    if (state.tab === 'ai') return loadTelemetry();
  }

  function enterApp(email) {
    document.getElementById('admin-email-label').textContent = email || 'admin';
    document.getElementById('login-view').classList.add('hidden');
    document.getElementById('app-view').classList.remove('hidden');
    switchTab('overview');
  }

  document.getElementById('login-form').addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const errBox = document.getElementById('login-error');
    errBox.classList.add('hidden');
    try {
      const email = document.getElementById('login-email').value.trim();
      const password = document.getElementById('login-password').value;
      const data = await api('/api/admin/login', {
        method: 'POST',
        body: JSON.stringify({ email, password }),
      });
      sessionStorage.setItem(TOKEN_KEY, data.token);
      sessionStorage.setItem(EMAIL_KEY, data.admin.email);
      enterApp(data.admin.email);
    } catch (err) {
      errBox.textContent = err.message;
      errBox.classList.remove('hidden');
    }
  });

  for (const btn of document.querySelectorAll('.tab')) {
    btn.addEventListener('click', () => switchTab(btn.dataset.tab));
  }
  document.getElementById('logout-btn').addEventListener('click', logout);
  document.getElementById('refresh-btn').addEventListener('click', () =>
    refreshActiveTab().catch((err) => showToast(err.message, true))
  );

  for (const id of ['ticket-q', 'ticket-status', 'ticket-category', 'ticket-role']) {
    document.getElementById(id).addEventListener('input', () =>
      loadTickets().catch((err) => showToast(err.message, true))
    );
  }
  for (const id of ['user-q', 'user-role']) {
    document.getElementById(id).addEventListener('input', () =>
      loadUsers().catch((err) => showToast(err.message, true))
    );
  }
  for (const id of ['tel-level', 'tel-source']) {
    document.getElementById(id).addEventListener('change', () =>
      loadTelemetry().catch((err) => showToast(err.message, true))
    );
  }
  for (const btn of document.querySelectorAll('[data-export-type]')) {
    btn.addEventListener('click', () =>
      downloadDataset(btn.dataset.exportType, btn.dataset.exportFormat)
    );
  }

  if (getToken()) {
    enterApp(sessionStorage.getItem(EMAIL_KEY) || 'admin');
  }
})();
