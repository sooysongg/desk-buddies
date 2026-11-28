// Small helpers shared by the strip and the settings window.
const T = window.__TAURI__;
const invoke = (cmd, args) => T.core.invoke(cmd, args);
const store = {
  get(k, d) { try { const v = localStorage.getItem("db." + k); return v === null ? d : v; } catch { return d; } },
  set(k, v) { try { v === null ? localStorage.removeItem("db." + k) : localStorage.setItem("db." + k, v); } catch {} },
};
const today = () => new Date().toISOString().slice(0, 10);

// Turns a picked/pasted/dropped image into a small base64 PNG (fits in a live message).
function imageToBase64(file) {
  return new Promise((resolve, reject) => {
    if (!file || !file.type.startsWith("image/")) return reject(new Error("Not an image"));
    const img = new Image();
    img.onload = () => {
      const s = Math.min(1, 256 / Math.max(img.width, img.height));
      const c = document.createElement("canvas");
      c.width = Math.round(img.width * s); c.height = Math.round(img.height * s);
      c.getContext("2d").drawImage(img, 0, 0, c.width, c.height);
      URL.revokeObjectURL(img.src);
      resolve(c.toDataURL("image/png").split(",")[1]);
    };
    img.onerror = reject;
    img.src = URL.createObjectURL(file);
  });
}
