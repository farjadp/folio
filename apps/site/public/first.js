// Runs before the first paint, so the page does not change color or shape while it loads. Plain JavaScript: it is served as it is.
(function () {
  var html = document.documentElement;
  try {
    var theme = localStorage.getItem("folio-site-theme");
    if (theme === "light" || theme === "dark") html.dataset.theme = theme;
    var lang = localStorage.getItem("folio-site-lang");
    if (location.pathname === "/" && !location.hash && (lang === "fa" || lang === "en")) location.replace("/" + lang + "/");
  } catch (e) { /* Storage is blocked: the system's theme is used and nothing is remembered. */ }
  html.classList.add("js");
  if (matchMedia("(min-width: 1024px) and (min-height: 560px) and (prefers-reduced-motion: no-preference)").matches) html.classList.add("turn");
})();
