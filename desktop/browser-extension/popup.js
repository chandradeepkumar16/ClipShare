const api = typeof browser !== "undefined" ? browser : chrome;

api.runtime.sendMessage({ type: "CLIPSHARE_POPUP_STATUS" }, (res) => {
  const dot = document.getElementById("dot");
  const status = document.getElementById("status");
  const browser = document.getElementById("browser");
  const list = document.getElementById("list");

  if (!res) {
    status.textContent = "Bridge Unavailable";
    return;
  }

  browser.textContent = res.browserName || "";
  if (res.connected) {
    dot.style.background = "#30D158";
    status.textContent = "Connected to Nearbind";
  } else {
    dot.style.background = "#FF453A";
    status.textContent = "Nearbind app not running";
  }

  const sessions = Array.isArray(res.sessions) ? res.sessions : [];
  if (sessions.length === 0) {
    list.innerHTML = `<div class="card"><div class="sub">No active video or audio tabs detected right now.</div></div>`;
  } else {
    list.innerHTML = sessions
      .map(
        (s) => `
      <div class="card">
        <div class="title">${(s.title || "Media").replace(/[<>&]/g, "")}</div>
        <div class="sub">${(s.siteName || "").replace(/[<>&]/g, "")} • ${(s.status || "").replace(/[<>&]/g, "")}</div>
      </div>`
      )
      .join("");
  }
});
