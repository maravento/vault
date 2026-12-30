/* CaptureFox background toolbar action
   FILE: capturefox/extension/background.js */
// The toolbar tooltip follows the browser language; the manifest holds the English one
if (/^es\b/i.test(navigator.languages?.[0] || navigator.language || '')) browser.action.setTitle({ title: 'Abrir CaptureFox' });
browser.action.onClicked.addListener(async () => {
  const url = browser.runtime.getURL('index.html');
  const tabs = await browser.tabs.query({});
  const existing = tabs.find(tab => tab.url?.split('#')[0] === url);
  if (existing) {
    await browser.tabs.update(existing.id, { active: true });
    await browser.windows.update(existing.windowId, { focused: true });
    return;
  }
  await browser.tabs.create({ url });
});
