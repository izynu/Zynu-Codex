/* Zynu-Codex Website — Minimal JS */

// Smooth scroll for anchor links
document.querySelectorAll('a[href^="#"]').forEach(anchor => {
  anchor.addEventListener('click', function(e) {
    const target = document.querySelector(this.getAttribute('href'));
    if (target) {
      e.preventDefault();
      target.scrollIntoView({ behavior: 'smooth', block: 'start' });
    }
  });
});

// Active nav highlighting
const currentPath = window.location.pathname;
document.querySelectorAll('nav a').forEach(link => {
  if (link.getAttribute('href') === currentPath ||
      (currentPath !== '/' && link.getAttribute('href') !== '/' && currentPath.startsWith(link.getAttribute('href')))) {
    link.classList.add('active');
  }
});

// Copy code blocks
document.querySelectorAll('pre').forEach(pre => {
  const btn = document.createElement('button');
  btn.textContent = 'Copy';
  btn.className = 'copy-btn';
  btn.style.cssText = `
    position: absolute;
    top: 8px;
    right: 8px;
    padding: 4px 10px;
    font-size: 0.6875rem;
    font-weight: 500;
    border-radius: 4px;
    background: rgba(255,255,255,0.1);
    border: 1px solid rgba(255,255,255,0.2);
    color: inherit;
    cursor: pointer;
    opacity: 0;
    transition: opacity 0.15s;
  `;
  pre.style.position = 'relative';
  pre.appendChild(btn);

  pre.addEventListener('mouseenter', () => btn.style.opacity = '1');
  pre.addEventListener('mouseleave', () => btn.style.opacity = '0');

  btn.addEventListener('click', async () => {
    const code = pre.querySelector('code').textContent;
    await navigator.clipboard.writeText(code);
    btn.textContent = 'Copied!';
    setTimeout(() => btn.textContent = 'Copy', 2000);
  });
});

// Theme detection (respects system preference, no toggle needed)
const prefersDark = window.matchMedia('(prefers-color-scheme: dark)');
const root = document.documentElement;

function applyTheme(e) {
  // CSS handles this via @media, but we can force if needed
  if (e.matches) {
    root.style.colorScheme = 'dark';
  } else {
    root.style.colorScheme = 'light';
  }
}

prefersDark.addEventListener('change', applyTheme);
applyTheme(prefersDark);
