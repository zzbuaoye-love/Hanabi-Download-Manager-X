import { browser } from 'wxt/browser';

const input = document.querySelector<HTMLInputElement>('#key')!;
const status = document.querySelector<HTMLOutputElement>('#status')!;
input.addEventListener('change', async () => {
  const file = input.files?.[0];
  if (!file) return;
  try {
    if (file.size > 128) throw new Error();
    const key = (await file.text()).trim();
    if (atob(key).length !== 32) throw new Error();
    await browser.storage.local.set({ bridgePairKey: key });
    status.value = '配对密钥已保存';
  } catch {
    status.value = '无法读取配对密钥';
  }
  input.value = '';
});
