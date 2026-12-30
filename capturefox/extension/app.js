/* CaptureFox panel controller
   FILE: capturefox/extension/app.js */
import { RecordingStore } from './storage.js';
import { CaptureSession } from './recorder.js';
import { makeSeekable } from './webm.js';
const $ = id => document.getElementById(id);
// Spanish when the main browser language is Spanish, English otherwise.
// Keys are the English texts; a text without an entry is shown as written.
const ES = /^es\b/i.test(navigator.languages?.[0] || navigator.language || '') ? {
  'Your screen. Your file.': 'Su pantalla. Su archivo.',
  'Sections': 'Secciones',
  'Record': 'Grabar',
  'Library': 'Biblioteca',
  'Settings': 'Ajustes',
  '● Saved locally': '● Guardado en este equipo',
  'RECORDING STUDIO': 'ESTUDIO DE GRABACIÓN',
  'Share what you see.': 'Comparta lo que ve.',
  'Record your screen, camera, and voice.': 'Grabe su pantalla, cámara y voz.',
  'Preparing storage…': 'Preparando el almacenamiento…',
  'Prepare your capture': 'Prepare la captura',
  'What to record': 'Qué grabar',
  'Screen': 'Pantalla',
  'Window or entire screen': 'Ventana o pantalla completa',
  'Camera': 'Cámara',
  'Record yourself': 'Grábese a usted',
  'Screen and camera': 'Pantalla y cámara',
  'Add your camera to the recording': 'Añada su cámara a la grabación',
  'No audio': 'Sin audio',
  'Microphone': 'Micrófono',
  'System audio': 'Audio del sistema',
  'Microphone and system audio': 'Micrófono y audio del sistema',
  'Default': 'Predeterminado',
  'System audio input': 'Entrada de audio del sistema',
  'Select CaptureFox_System_Audio': 'Seleccione CaptureFox_System_Audio',
  'Refresh devices': 'Actualizar dispositivos',
  'Enable CaptureFox_System_Audio with the local helper. Refresh devices and select it to record system audio.': 'Active CaptureFox_System_Audio con el script local. Actualice los dispositivos y selecciónelo para grabar el audio del sistema.',
  'Recording preview': 'Vista previa de la grabación',
  'Ready to record': 'Listo para grabar',
  '● Start recording': '● Iniciar grabación',
  'Pause': 'Pausar',
  'Resume': 'Reanudar',
  'Stop': 'Detener',
  'Recordings are stored in this browser. Download the files you want to keep.': 'Las grabaciones se guardan en este navegador. Descargue los archivos que quiera conservar.',
  'YOUR FILES': 'SUS ARCHIVOS',
  'Play and download your recordings.': 'Reproduzca y descargue sus grabaciones.',
  'Refresh library': 'Actualizar biblioteca',
  'Your first capture starts here': 'Su primera captura empieza aquí',
  'Finished recordings will appear in this library.': 'Las grabaciones terminadas aparecerán en esta biblioteca.',
  'MAKE IT YOURS': 'A SU MEDIDA',
  'Choose quality and composition before recording.': 'Elija la calidad y la composición antes de grabar.',
  'Video': 'Vídeo',
  'Maximum resolution': 'Resolución máxima',
  'Frames per second': 'Fotogramas por segundo',
  'Quality depends on your device and selected source.': 'La calidad depende del dispositivo y de la fuente elegida.',
  'Camera overlay': 'Cámara superpuesta',
  'Position': 'Posición',
  'Bottom right': 'Abajo a la derecha',
  'Bottom left': 'Abajo a la izquierda',
  'Top right': 'Arriba a la derecha',
  'Top left': 'Arriba a la izquierda',
  'Shape': 'Forma',
  'Circle': 'Círculo',
  'Rectangle': 'Rectángulo',
  'Size': 'Tamaño',
  'Small': 'Pequeño',
  'Medium': 'Mediano',
  'Large': 'Grande',
  'Recording volume': 'Volumen de grabación',
  'The center keeps the original volume. Higher values may distort audio.': 'El centro mantiene el volumen original. Los valores más altos pueden distorsionar el audio.',
  'System audio on Linux': 'Audio del sistema en Linux',
  'From the CaptureFox project folder, enable the virtual input before recording. Then select CaptureFox_System_Audio.': 'Desde la carpeta del proyecto CaptureFox, active la entrada virtual antes de grabar. Después seleccione CaptureFox_System_Audio.',
  'Disable the virtual input when finished:': 'Desactive la entrada virtual al terminar:',
  'Close': 'Cerrar',
  'Close playback': 'Cerrar la reproducción',
  'Preparing capture…': 'Preparando la captura…',
  'Recording': 'Grabando',
  'Paused': 'En pausa',
  'Saving…': 'Guardando…',
  'Input': 'Entrada',
  'Saved': 'Guardada',
  'Partial': 'Parcial',
  'Interrupted': 'Interrumpida',
  'In progress': 'En curso',
  'Play': 'Reproducir',
  'Download': 'Descargar',
  'Delete': 'Eliminar',
  'Permanently delete this recording?': '¿Eliminar esta grabación para siempre?',
  '{used} used of {total} available': '{used} usados de {total} disponibles',
  'Interrupted recordings were recovered. Check the library.': 'Se recuperaron grabaciones interrumpidas. Revise la biblioteca.',
  'CaptureFox is already open in another tab. Use that tab.': 'CaptureFox ya está abierto en otra pestaña. Use esa pestaña.',
  'This browser does not support the locking required to protect recordings.': 'Este navegador no admite el bloqueo necesario para proteger las grabaciones.',
  'A recording is already in progress.': 'Ya hay una grabación en curso.',
  'Select a valid video source.': 'Seleccione una fuente de vídeo válida.',
  'Enable CaptureFox_System_Audio and click Refresh devices.': 'Active CaptureFox_System_Audio y pulse Actualizar dispositivos.',
  'Microphone and system audio must use different inputs.': 'El micrófono y el audio del sistema deben usar entradas distintas.',
  'Screen capture was canceled.': 'Se canceló la captura de pantalla.',
  'The selected input did not provide audio.': 'La entrada elegida no entregó audio.',
  'A recording chunk could not be saved. Recording was stopped.': 'No se pudo guardar un fragmento. La grabación se detuvo.',
  'The video recorder failed.': 'Falló la grabadora de vídeo.',
  'The transaction was canceled.': 'Se canceló la operación.',
  'Invalid recording chunk.': 'Fragmento de grabación no válido.',
  'Recording missing, closed, or chunk sequence invalid.': 'La grabación no existe, está cerrada o sus fragmentos no siguen el orden.',
  'Invalid final status.': 'Estado final no válido.',
  'Recording not found.': 'No se encontró la grabación.',
  'The recording chunks are incomplete.': 'Faltan fragmentos de la grabación.'
} : null;
const tx = text => ES?.[text] || text;
if (ES) {
  document.documentElement.lang = 'es';
  const nodes = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  while (nodes.nextNode()) {
    const text = nodes.currentNode.data.trim();
    if (ES[text]) nodes.currentNode.data = nodes.currentNode.data.replace(text, ES[text]);
  }
  document.querySelectorAll('[aria-label]').forEach(node => { node.ariaLabel = tx(node.ariaLabel); });
}
// Recordings are stored with an English title; Spanish rebuilds it from the date
const titleOf = row => ES ? `Grabación ${new Date(row.createdAt).toLocaleString('es')}` : row.title;
const store = new RecordingStore();
const session = new CaptureSession({ store, preview: $('preview'), canvas: $('composition') });
const fields = ['audioMode','micSelect','cameraSelect','systemSelect','quality','frameRate',
  'cameraPosition','cameraShape','cameraSize','micGain','systemGain'];
let owner = false, playerURL;
const notice = message => { $('notice').textContent = tx(message); $('notice').hidden = !message; };
const duration = ms => new Date(Math.max(0, ms)).toISOString().slice(11, 19);
const size = bytes => `${(bytes / 1024 / 1024).toFixed(1)} MB`;
function controls() {
  const busy = session.state !== 'idle';
  $('startBtn').disabled = busy || !owner;
  $('pauseBtn').disabled = !['recording','paused'].includes(session.state);
  $('pauseBtn').textContent = session.state === 'paused' ? tx('Resume') : tx('Pause');
  $('stopBtn').disabled = !['recording','paused'].includes(session.state);
  for (const id of fields.filter(id => !id.endsWith('Gain'))) $(id).disabled = busy;
  document.querySelectorAll('[name=captureMode]').forEach(input => input.disabled = busy);
  $('refreshDevices').disabled = busy || !owner;
  $('status').textContent = tx(({ idle: 'Ready to record', starting: 'Preparing capture…',
    recording: 'Recording', paused: 'Paused', stopping: 'Saving…' })[session.state]);
}
function settings() {
  return { mode: document.querySelector('[name=captureMode]:checked').value,
    audio: $('audioMode').value, micId: $('micSelect').value, cameraId: $('cameraSelect').value,
    systemId: $('systemSelect').value, quality: $('quality').value, fps: Number($('frameRate').value),
    cameraPosition: $('cameraPosition').value, cameraShape: $('cameraShape').value,
    cameraSize: $('cameraSize').value, micGain: Number($('micGain').value),
    systemGain: Number($('systemGain').value) };
}
async function devices(requestPermission = false) {
  if (requestPermission) {
    const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
    stream.getTracks().forEach(track => track.stop());
  }
  const list = await navigator.mediaDevices.enumerateDevices();
  for (const [id, kind] of [['micSelect','audioinput'],['systemSelect','audioinput'],['cameraSelect','videoinput']]) {
    const previous = $(id).value;
    $(id).replaceChildren();
    const candidates = list.filter(device => device.kind === kind);
    for (const [index, device] of candidates.entries()) {
      const option = document.createElement('option');
      option.value = device.deviceId;
      option.textContent = device.label || `${tx(kind === 'videoinput' ? 'Camera' : 'Input')} ${index + 1}`;
      $(id).append(option);
    }
    if (candidates.some(device => device.deviceId === previous)) $(id).value = previous;
    if (id === 'systemSelect') {
      const virtual = candidates.find(device => device.label.includes('CaptureFox_System_Audio'));
      if (virtual) $(id).value = virtual.deviceId;
      else if (!previous) $(id).value = '';
    }
    if (id === 'micSelect' && candidates.find(device => device.deviceId === $(id).value)?.label.includes('CaptureFox_System_Audio')) {
      const mic = candidates.find(device => !device.label.includes('CaptureFox_System_Audio'));
      $(id).value = mic?.deviceId || '';
    }
  }
}
async function library() {
  const rows = await store.list();
  $('library-grid').replaceChildren(); $('empty-state').hidden = rows.length !== 0;
  for (const row of rows) {
    const card = document.createElement('article'); card.className = 'recording-card';
    const title = document.createElement('h3'); title.textContent = titleOf(row);
    const info = document.createElement('p');
    const state = { complete: 'Saved', failed: 'Partial', interrupted: 'Interrupted', recording: 'In progress' }[row.status];
    info.textContent = `${duration(row.durationMs)} · ${size(row.bytes)} · ${tx(state)}`;
    card.append(title, info);
    for (const [label, action] of [
      ['Play', async () => {
        closePlayer(); playerURL = URL.createObjectURL(await store.getBlob(row.id));
        $('playback').src = playerURL; $('playback-title').textContent = titleOf(row);
        $('player-dialog').showModal();
      }],
      ['Download', async () => {
        const original = await store.getBlob(row.id);
        const result = row.durationMs > 0
          ? await makeSeekable(original, row.durationMs) : { blob: original };
        const url = URL.createObjectURL(result.blob);
        const anchor = document.createElement('a'); anchor.href = url;
        anchor.download = `CaptureFox-${new Date(row.createdAt).toISOString().replace(/[:.]/g,'-')}.webm`;
        document.body.append(anchor); anchor.click(); anchor.remove();
        setTimeout(() => URL.revokeObjectURL(url), 300000);
      }],
      ['Delete', async () => {
        if (confirm(tx('Permanently delete this recording?'))) {
          await store.remove(row.id); await library();
        }
      }]
    ]) {
      const button = document.createElement('button'); button.textContent = tx(label);
      button.disabled = row.status === 'recording' || (!row.bytes && label !== 'Delete');
      button.addEventListener('click', () => action().catch(error => notice(error.message)));
      card.append(button);
    }
    $('library-grid').append(card);
  }
  const estimate = await store.estimate();
  $('storage-state').textContent = tx('{used} used of {total} available')
    .replace('{used}', size(estimate.usage || 0)).replace('{total}', size(estimate.quota || 0));
}
function closePlayer() {
  $('playback').pause(); $('playback').removeAttribute('src'); $('playback').load();
  if (playerURL) URL.revokeObjectURL(playerURL); playerURL = null;
}
$('closePlayer').addEventListener('click', () => $('player-dialog').close());
$('player-dialog').addEventListener('close', closePlayer);
$('refreshDevices').addEventListener('click', () => devices(true).catch(error => notice(error.message)));
$('refreshLibrary').addEventListener('click', () => library().catch(error => notice(error.message)));
$('startBtn').addEventListener('click', () => {
  notice('');
  session.start(settings()).then(() => { session.done.catch(() => {}); }).catch(error => notice(error.message));
});
$('pauseBtn').addEventListener('click', () => session.state === 'paused' ? session.resume() : session.pause());
$('stopBtn').addEventListener('click', () => session.stop().catch(error => notice(error.message)));
for (const [id, name] of [['micGain','microphone'],['systemGain','system']])
  $(id).addEventListener('input', () => session.setGain(name, Number($(id).value)));
session.addEventListener('state', controls);
session.addEventListener('error', event => notice(event.detail.message));
session.addEventListener('finished', () => library().catch(error => notice(error.message)));
setInterval(() => { $('timer').textContent = duration(session.elapsed); }, 250);
window.addEventListener('beforeunload', event => {
  if (session.state !== 'idle') { event.preventDefault(); event.returnValue = ''; }
});
document.querySelectorAll('[data-view]').forEach(button => button.addEventListener('click', () => {
  document.querySelectorAll('[data-panel]').forEach(panel => panel.hidden = panel.dataset.panel !== button.dataset.view);
  document.querySelectorAll('[data-view]').forEach(item => {
    item.classList.toggle('active', item === button);
    item.ariaCurrent = item === button ? 'page' : null;
  });
}));
[...document.querySelectorAll('[data-view]')]
  .find(button => button.dataset.view === location.hash.slice(1))?.click();
async function initialize() {
  await store.open();
  const recovered = await store.recoverInterrupted();
  if (recovered) notice('Interrupted recordings were recovered. Check the library.');
  await devices(); await library(); controls();
}
controls();
if (navigator.locks) {
  navigator.locks.request('captura-recorder-owner', { ifAvailable: true }, async lock => {
    if (!lock) { notice('CaptureFox is already open in another tab. Use that tab.'); return; }
    owner = true;
    await initialize();
    await new Promise(resolve => window.addEventListener('pagehide', resolve, { once: true }));
  }).catch(error => notice(error.message));
} else notice('This browser does not support the locking required to protect recordings.');
