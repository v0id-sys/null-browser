function (entry) {
  "use strict";
  if (window !== window.top || location.protocol !== "https:" ||
      location.origin !== entry.site) return false;
  const visible = field => !field.disabled && !field.readOnly &&
    field.getClientRects().length && getComputedStyle(field).visibility === "visible";
  const fields = Array.from(document.querySelectorAll('input[type="password"]'))
    .filter(field => visible(field) && field.autocomplete !== "new-password");
  if (fields.length !== 1) return false;
  const password = fields[0], form = password.form;
  if (form && (new URL(form.action, location.href)).origin !== entry.site) return false;
  const user = Array.from((form || document).querySelectorAll(
    'input[autocomplete="username"],input[type="email"],input[type="text"],input:not([type])'
  )).filter(visible).pop();
  if (user && user.value && user.value !== entry.user) return false;
  for (const [field, value] of [[user, entry.user],[password, entry.secret]]) {
    if (!field || !field.isConnected || location.origin !== entry.site) continue;
    field.value = value;
    field.dispatchEvent(new Event("input", {bubbles:true}));
    field.dispatchEvent(new Event("change", {bubbles:true}));
  }
  return true;
}
