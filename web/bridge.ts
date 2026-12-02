type Reply = { id: string; result: unknown; error?: string };
type NativeEvent = { name: string; payload: unknown };
declare global {
  interface Window {
    webkit?: { messageHandlers?: { guanlan?: { postMessage: (body: unknown) => void } } };
    __nativeReply?: (reply: Reply) => void;
    __nativeEvent?: (event: NativeEvent) => void;
  }
}
const pending = new Map<string, { resolve: (value: unknown) => void; reject: (error: Error) => void; timer: ReturnType<typeof setTimeout> }>();
const listeners = new Set<(event: NativeEvent) => void>();
window.__nativeReply = ({ id, result, error }) => {
  const callback = pending.get(id); if (!callback) return;
  clearTimeout(callback.timer); pending.delete(id);
  if (error) callback.reject(new Error(error)); else callback.resolve(result);
};
window.__nativeEvent = event => listeners.forEach(listener => listener(event));
export function subscribe(listener: (event: NativeEvent) => void) { listeners.add(listener); return () => { listeners.delete(listener); }; }
export function invoke<T = unknown>(action: string, payload: Record<string, unknown> = {}): Promise<T> {
  return new Promise((resolve, reject) => {
    const handler = window.webkit?.messageHandlers?.guanlan;
    if (!handler) { reject(new Error('请打开已构建的「观澜.app」。浏览器预览不连接真实行情和本机数据。')); return; }
    const id = crypto.randomUUID();
    const timer = setTimeout(() => { pending.delete(id); if (action === 'analyze') handler.postMessage({ id: crypto.randomUUID(), action: 'cancelResearch', payload: { symbol: payload.symbol } }); reject(new Error('请求超时，研究已请求取消；已完成步骤保留。')); }, action === 'analyze' ? 960_000 : 120_000);
    pending.set(id, { resolve: resolve as (v: unknown) => void, reject, timer });
    handler.postMessage({ id, action, payload });
  });
}
