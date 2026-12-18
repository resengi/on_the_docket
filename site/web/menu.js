// The menu on narrow screens is the browser's own <details>, so it works
// without JavaScript. This only closes it on Escape or a click elsewhere.
// First-party, and it stores nothing.
document.querySelectorAll('details.menu').forEach((menu) => {
  document.addEventListener('click', (e) => {
    if (menu.open && !menu.contains(e.target)) menu.open = false;
  });
  menu.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && menu.open) {
      menu.open = false;
      menu.querySelector('summary').focus();
    }
  });
});
