(() => {
  if (!window.firebase || !window.FICHAPET_FIREBASE_CONFIG) {
    return;
  }
  firebase.initializeApp(window.FICHAPET_FIREBASE_CONFIG);
  const auth = firebase.auth();
  const db = firebase.firestore();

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
    users: [],
    pets: [],
    tickets: [],
    telemetry: [],
    selectedTicketId: null,
    selectedUserId: null,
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
    setTimeout(() => toast.classList.add('hidden'), 4200);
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

  function resetViews() {
    state = {
      tab: 'overview',
      users: [],
      pets: [],
      tickets: [],
      telemetry: [],
      selectedTicketId: null,
      selectedUserId: null,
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
        el('p', { class: 'muted' }, 'Selecciona una cuenta para ver sus datos, mascotas vinculadas, editar su perfil o enviar correo de recuperación.')
      );
    }
    document.getElementById('app-view').classList.add('hidden');
    document.getElementById('login-view').classList.remove('hidden');
  }

  async function verifyAdminAndLoad(user) {
    const adminSnap = await db.collection('admins').doc(user.uid).get();
    if (!adminSnap.exists) {
      await auth.signOut();
      throw new Error(
        `La cuenta ${user.email || user.uid} no figura en admins/{uid}. Agrégala en Firebase Console > Firestore.`
      );
    }
    document.getElementById('admin-email-label').textContent = user.email || user.uid;
    document.getElementById('login-view').classList.add('hidden');
    document.getElementById('app-view').classList.remove('hidden');
    await refreshAll();
  }

  async function refreshAll() {
    const [usersSnap, petsSnap, ticketsSnap, telSnap] = await Promise.all([
      db.collection('users').get(),
      db.collection('pets').get(),
      db.collection('support_tickets').orderBy('createdAt', 'desc').get(),
      db.collection('telemetry_events').orderBy('createdAt', 'desc').limit(150).get(),
    ]);

    state.users = usersSnap.docs.map((d) => ({ ...d.data(), id: d.id }));
    state.pets = petsSnap.docs.map((d) => d.data());
    state.tickets = ticketsSnap.docs.map((d) => ({ ...d.data(), id: d.id }));
    state.telemetry = telSnap.docs.map((d) => d.data());

    renderOverview();
    renderTicketsList();
    renderUsersList();
    renderTelemetry();
    if (state.selectedUserId) {
      const u = state.users.find((x) => x.id === state.selectedUserId);
      if (u) renderUserDetail(u);
    }
  }

  function renderOverview() {
    const totalVets = state.users.filter((u) => u.role === 'vet').length;
    const totalOwners = state.users.filter((u) => u.role !== 'vet').length;
    const openTickets = state.tickets.filter(
      (t) => t.status === 'open' || t.status === 'in_review'
    ).length;
    let activePrescriptions = 0;
    for (const p of state.pets) {
      activePrescriptions += Array.isArray(p.prescriptions) ? p.prescriptions.length : 0;
    }

    const grid = document.getElementById('kpi-grid');
    clear(grid);
    const items = [
      ['Total Usuarios', state.users.length],
      ['Veterinarios', totalVets],
      ['Dueños', totalOwners],
      ['Mascotas', state.pets.length],
      ['Récipes Emitidos', activePrescriptions],
      ['Tickets Activos', openTickets],
      ['Errores Telemetría', state.telemetry.length],
    ];
    for (const [label, value] of items) {
      const card = el('div', { class: 'kpi-card' });
      card.appendChild(el('div', { class: 'kpi-value' }, String(value)));
      card.appendChild(el('div', { class: 'kpi-label' }, label));
      grid.appendChild(card);
    }

    const list = document.getElementById('recent-tickets-list');
    clear(list);
    const recent = state.tickets.slice(0, 8);
    if (!recent.length) {
      list.appendChild(el('p', { class: 'muted' }, 'No hay solicitudes registradas todavía.'));
      return;
    }
    for (const t of recent) {
      const btn = el('button', { class: 'list-item', type: 'button' });
      const top = el('div', { class: 'row-between' });
      top.appendChild(el('strong', {}, t.title || 'Sin título'));
      top.appendChild(statusPill(t.status || 'open'));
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

  function filteredTickets() {
    const q = document.getElementById('ticket-q').value.trim().toLowerCase();
    const status = document.getElementById('ticket-status').value;
    const category = document.getElementById('ticket-category').value;
    const role = document.getElementById('ticket-role').value;

    return state.tickets.filter((t) => {
      if (status && t.status !== status) return false;
      if (category && t.category !== category) return false;
      if (role && t.userRole !== role) return false;
      if (q) {
        const hay = `${t.title || ''} ${t.description || ''} ${t.userName || ''} ${t.clinicName || ''}`.toLowerCase();
        if (!hay.includes(q)) return false;
      }
      return true;
    });
  }

  function renderTicketsList() {
    const list = document.getElementById('tickets-list');
    clear(list);
    const rows = filteredTickets();
    if (!rows.length) {
      list.appendChild(el('p', { class: 'muted' }, 'No hay solicitudes que coincidan con el filtro.'));
      return;
    }
    for (const t of rows) {
      const item = el('button', {
        type: 'button',
        class: `list-item ${state.selectedTicketId === t.id ? 'selected' : ''}`,
      });
      const top = el('div', { class: 'row-between' });
      top.appendChild(el('strong', {}, t.title || 'Sin título'));
      top.appendChild(statusPill(t.status || 'open'));
      item.appendChild(top);
      item.appendChild(
        el(
          'div',
          { class: 'muted' },
          `${t.userRole === 'vet' ? 'Vet' : 'Dueño'}: ${t.userName || 'Usuario'} · ${CATEGORY_LABELS[t.category] || t.category} · ${t.createdAt ? new Date(t.createdAt).toLocaleString() : ''}`
        )
      );
      item.addEventListener('click', () => {
        state.selectedTicketId = t.id;
        renderTicketsList();
        loadAndRenderTicketDetail(t).catch((e) => showToast(e.message, true));
      });
      list.appendChild(item);
      if (state.selectedTicketId === t.id) {
        loadAndRenderTicketDetail(t).catch((e) => showToast(e.message, true));
      }
    }
  }

  let ticketDetailRequestSeq = 0;

  async function loadAndRenderTicketDetail(t) {
    const seq = ++ticketDetailRequestSeq;
    const pane = document.getElementById('ticket-detail');
    clear(pane);
    pane.className = 'card detail-pane stack';

    let internalNotes = '';
    try {
      const notesSnap = await db
        .collection('support_tickets')
        .doc(t.id)
        .collection('internal')
        .doc('notes')
        .get();
      if (notesSnap.exists && notesSnap.data()) {
        internalNotes = notesSnap.data().adminNotes || '';
      }
    } catch (_) {}

    if (seq !== ticketDetailRequestSeq || state.selectedTicketId !== t.id) {
      return;
    }
    clear(pane);

    const userObj = state.users.find((u) => u.id === t.userId);

    pane.appendChild(el('h3', { class: 'm-0' }, t.title || 'Sin título'));
    pane.appendChild(
      el(
        'div',
        { class: 'muted' },
        `${t.userRole === 'vet' ? 'Veterinario' : 'Dueño'} · ${t.userName || 'Usuario'} (${userObj && userObj.email ? userObj.email : t.userId}) · ${t.platform || 'N/D'} ${t.appVersion || ''}`
      )
    );
    pane.appendChild(el('p', {}, t.description || ''));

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
    notesArea.value = internalNotes;
    const tagsInput = el('input', { type: 'text', placeholder: 'recetas, qr, notificaciones' });
    tagsInput.value = Array.isArray(t.tags) ? t.tags.join(', ') : '';

    const addField = (label, ctrl) => {
      const wrap = el('label', { class: 'field' });
      wrap.appendChild(el('span', {}, label));
      wrap.appendChild(ctrl);
      form.appendChild(wrap);
    };
    addField('Estado', statusSel);
    addField('Prioridad', prioSel);
    addField('Respuesta visible para el usuario en la app', replyArea);
    addField('Notas internas del equipo (solo Firestore admins)', notesArea);
    addField('Etiquetas para análisis / IA (separadas por coma)', tagsInput);

    form.appendChild(el('button', { type: 'submit', class: 'btn btn-primary' }, 'Guardar y responder'));
    form.addEventListener('submit', async (ev) => {
      ev.preventDefault();
      try {
        const nowIso = new Date().toISOString();
        const nextStatus = statusSel.value;
        const resolvedAt =
          nextStatus === 'resolved' || nextStatus === 'closed'
            ? t.resolvedAt || nowIso
            : '';

        await db.collection('support_tickets').doc(t.id).update({
          status: nextStatus,
          priority: prioSel.value,
          adminReply: replyArea.value.trim(),
          tags: tagsInput.value
            .split(',')
            .map((s) => s.trim())
            .filter(Boolean)
            .slice(0, 20),
          updatedAt: nowIso,
          resolvedAt,
        });

        await db
          .collection('support_tickets')
          .doc(t.id)
          .collection('internal')
          .doc('notes')
          .set({
            adminNotes: notesArea.value.trim(),
            updatedAt: nowIso,
          });

        showToast('Solicitud actualizada en Cloud Firestore');
        await refreshAll();
      } catch (err) {
        showToast(err.message, true);
      }
    });
    pane.appendChild(form);
  }

  function filteredUsers() {
    const q = document.getElementById('user-q').value.trim().toLowerCase();
    const role = document.getElementById('user-role').value;
    return state.users.filter((u) => {
      if (role && u.role !== role) return false;
      if (q) {
        const hay = `${u.name || ''} ${u.email || ''} ${u.clinicName || ''}`.toLowerCase();
        if (!hay.includes(q)) return false;
      }
      return true;
    });
  }

  function renderUsersList() {
    const list = document.getElementById('users-list');
    clear(list);
    const rows = filteredUsers();
    if (!rows.length) {
      list.appendChild(el('p', { class: 'muted' }, 'No hay usuarios que coincidan.'));
      return;
    }
    for (const u of rows) {
      const ownedCount = state.pets.filter((p) => p.ownerId === u.id).length;
      const linkedCount = state.pets.filter(
        (p) => Array.isArray(p.linkedVetIds) && p.linkedVetIds.includes(u.id)
      ).length;

      const item = el('button', {
        type: 'button',
        class: `list-item ${state.selectedUserId === u.id ? 'selected' : ''}`,
      });
      const top = el('div', { class: 'row-between' });
      top.appendChild(el('strong', {}, `${u.name || 'Sin nombre'} (${u.email || ''})`));
      top.appendChild(
        el(
          'span',
          { class: u.isSuspended ? 'pill pill-danger' : 'pill pill-muted' },
          u.isSuspended ? 'Suspendido' : u.role === 'vet' ? 'Veterinario' : 'Dueño'
        )
      );
      item.appendChild(top);
      item.appendChild(
        el(
          'div',
          { class: 'muted' },
          `${u.clinicName ? `Clínica: ${u.clinicName} · ` : ''}Mascotas propias: ${ownedCount} · Vinculadas: ${linkedCount}`
        )
      );
      item.addEventListener('click', () => {
        state.selectedUserId = u.id;
        renderUsersList();
        renderUserDetail(u);
      });
      list.appendChild(item);
    }
  }

  function renderUserDetail(u) {
    const pane = document.getElementById('user-detail');
    clear(pane);
    pane.className = 'card detail-pane stack';

    pane.appendChild(el('h3', { class: 'm-0' }, `${u.name || ''} · ${u.email || ''}`));
    const form = el('form', { class: 'stack' });
    const nameIn = el('input', { type: 'text' });
    nameIn.value = u.name || '';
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
    suspRow.appendChild(el('span', {}, 'Cuenta suspendida (bloquea acceso en app y reglas)'));
    form.appendChild(suspRow);

    const actions = el('div', { class: 'inline-controls' });
    const saveBtn = el('button', { type: 'submit', class: 'btn btn-primary' }, 'Guardar cambios');
    const resetBtn = el('button', { type: 'button', class: 'btn btn-danger' }, 'Enviar correo de recuperación');
    actions.appendChild(saveBtn);
    actions.appendChild(resetBtn);
    form.appendChild(actions);
    pane.appendChild(form);

    form.addEventListener('submit', async (ev) => {
      ev.preventDefault();
      try {
        await db.collection('users').doc(u.id).update({
          name: nameIn.value.trim(),
          phone: phoneIn.value.trim(),
          role: roleSel.value === 'vet' ? 'vet' : 'owner',
          clinicName: clinicIn.value.trim(),
          isSuspended: suspCb.checked,
          updatedAt: new Date().toISOString(),
        });
        showToast('Perfil actualizado en Firestore');
        await refreshAll();
      } catch (err) {
        showToast(err.message, true);
      }
    });

    resetBtn.addEventListener('click', async () => {
      try {
        await auth.sendPasswordResetEmail(u.email);
        showToast(`Enlace de restablecimiento enviado a ${u.email}`);
      } catch (err) {
        showToast(err.message, true);
      }
    });

    const userPets = state.pets.filter(
      (p) =>
        p.ownerId === u.id ||
        (Array.isArray(p.linkedVetIds) && p.linkedVetIds.includes(u.id))
    );
    pane.appendChild(el('h4', { class: 'mt-8' }, `Mascotas y vínculos (${userPets.length})`));
    if (!userPets.length) {
      pane.appendChild(el('p', { class: 'muted' }, 'Sin mascotas asociadas.'));
      return;
    }

    for (const p of userPets) {
      const card = el('div', { class: 'list-item' });
      const row = el('div', { class: 'row-between' });
      row.appendChild(
        el(
          'div',
          {},
          `${p.name || 'Sin nombre'} (${p.type || 'N/D'} · ${p.shareCode || ''}) — ${
            p.ownerId === u.id ? 'Dueño' : 'Paciente vinculado'
          }`
        )
      );
      if (p.ownerId !== u.id) {
        const unlinkBtn = el('button', { type: 'button', class: 'btn btn-danger' }, 'Desvincular');
        unlinkBtn.addEventListener('click', async () => {
          try {
            await db
              .collection('pets')
              .doc(String(p.id))
              .update({
                linkedVetIds: firebase.firestore.FieldValue.arrayRemove(u.id),
                updatedAt: new Date().toISOString(),
              });
            showToast('Vínculo vet-paciente eliminado');
            await refreshAll();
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

  function renderTelemetry() {
    const level = document.getElementById('tel-level').value;
    const rows = state.telemetry.filter((ev) => !level || ev.level === level);
    const list = document.getElementById('telemetry-list');
    clear(list);
    if (!rows.length) {
      list.appendChild(el('p', { class: 'muted' }, 'Sin errores registrados.'));
      return;
    }
    for (const ev of rows) {
      const box = el('div', { class: 'list-item' });
      const top = el('div', { class: 'row-between' });
      top.appendChild(el('strong', {}, `${ev.errorType || 'Evento'}: ${ev.message || ''}`));
      top.appendChild(
        el(
          'span',
          {
            class:
              ev.level === 'fatal' || ev.level === 'error'
                ? 'pill pill-danger'
                : 'pill pill-warn',
          },
          `${ev.source || 'client'} · ${ev.level || 'error'}`
        )
      );
      box.appendChild(top);
      box.appendChild(
        el(
          'div',
          { class: 'muted' },
          `${ev.route || '-'} · rol=${ev.userRole || '-'} · ${ev.platform || '-'} ${ev.appVersion || ''} · ${ev.createdAt ? new Date(ev.createdAt).toLocaleString() : ''}`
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
      const ds = window.FichaPetAiDataset;
      if (!ds) throw new Error('Módulo de exportación no cargado');

      const [clinical, feedback] = await Promise.all([
        type === 'clinical' || type === 'all' ? ds.buildClinicalDataset(state.pets) : [],
        type === 'feedback' || type === 'all' ? ds.buildFeedbackDataset(state.tickets) : [],
      ]);
      const combined =
        type === 'clinical' ? clinical : type === 'feedback' ? feedback : [...clinical, ...feedback];

      const isCsv = format === 'csv';
      const payload = isCsv ? ds.serializeCsv(combined) : ds.serializeJsonl(combined);
      const blob = new Blob([payload], {
        type: isCsv ? 'text/csv;charset=utf-8' : 'application/x-ndjson;charset=utf-8',
      });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `fichapet_ai_${type}.${isCsv ? 'csv' : 'jsonl'}`;
      document.body.appendChild(a);
      a.click();
      a.remove();
      URL.revokeObjectURL(url);
      showToast(`Dataset ${type.toUpperCase()} (${combined.length} registros) descargado`);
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
  }

  document.getElementById('login-form').addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const errEl = document.getElementById('login-error');
    errEl.classList.add('hidden');
    try {
      const email = document.getElementById('login-email').value.trim();
      const password = document.getElementById('login-password').value;
      const cred = await auth.signInWithEmailAndPassword(email, password);
      await verifyAdminAndLoad(cred.user);
    } catch (err) {
      errEl.textContent = err.message || 'No se pudo iniciar sesión';
      errEl.classList.remove('hidden');
    }
  });

  document.getElementById('logout-btn').addEventListener('click', async () => {
    await auth.signOut();
    resetViews();
  });

  document.getElementById('refresh-btn').addEventListener('click', () =>
    refreshAll().then(() => showToast('Datos actualizados')).catch((e) => showToast(e.message, true))
  );

  for (const btn of document.querySelectorAll('.tab')) {
    btn.addEventListener('click', () => switchTab(btn.dataset.tab));
  }

  for (const id of ['ticket-q', 'ticket-status', 'ticket-category', 'ticket-role']) {
    document.getElementById(id).addEventListener('input', renderTicketsList);
    document.getElementById(id).addEventListener('change', renderTicketsList);
  }
  for (const id of ['user-q', 'user-role']) {
    document.getElementById(id).addEventListener('input', renderUsersList);
    document.getElementById(id).addEventListener('change', renderUsersList);
  }
  document.getElementById('tel-level').addEventListener('change', renderTelemetry);

  for (const btn of document.querySelectorAll('[data-export-type]')) {
    btn.addEventListener('click', () =>
      downloadDataset(btn.dataset.exportType, btn.dataset.exportFormat)
    );
  }

  auth.onAuthStateChanged((user) => {
    if (!user) {
      resetViews();
      return;
    }
    verifyAdminAndLoad(user).catch((err) => {
      const errEl = document.getElementById('login-error');
      errEl.textContent = err.message;
      errEl.classList.remove('hidden');
      resetViews();
    });
  });
})();
