import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm';
import { SUPABASE_URL, SUPABASE_ANON_KEY } from './config.js';

export const db = createClient(SUPABASE_URL, SUPABASE_ANON_KEY);

const store = {
  get(k, d) { try { const v = localStorage.getItem(k); return v === null ? d : v; } catch { return d; } },
  set(k, v) { try { localStorage.setItem(k, v); } catch {} }
};

const dict = {
  fr: { home: 'Accueil', shop: 'Boutique', men: 'Homme', women: 'Femme', accessories: 'Accessoires', cart: 'Panier',
    heroText: 'Streetwear premium pour homme et femme. Paiement à la livraison partout au Maroc.',
    heroCta: 'Voir la boutique', newIn: 'Nouveautés', all: 'Tout voir', cats: 'Collections',
    newsTitle: 'Recevez les nouveautés en premier', newsBtn: "S'inscrire", newsPh: 'Votre e-mail',
    newsOk: 'Merci, vous êtes inscrit.', newsErr: "Inscription impossible. Vérifiez l'e-mail ou réessayez.",
    dup: 'Cet e-mail est déjà inscrit.', loading: 'Chargement…', empty: 'Aucun produit pour le moment.',
    loadErr: 'Impossible de charger les produits. Réessayez plus tard.', isNew: 'Nouveau', rights: 'Tous droits réservés.',
    lang: 'العربية', currency: 'MAD' },
  ar: { home: 'الرئيسية', shop: 'المتجر', men: 'رجال', women: 'نساء', accessories: 'إكسسوارات', cart: 'السلة',
    heroText: 'ستريت وير فاخر للرجال والنساء. الدفع عند الاستلام في جميع أنحاء المغرب.',
    heroCta: 'تصفح المتجر', newIn: 'وصل حديثاً', all: 'عرض الكل', cats: 'المجموعات',
    newsTitle: 'كن أول من يعرف الجديد', newsBtn: 'اشترك', newsPh: 'بريدك الإلكتروني',
    newsOk: 'شكراً، تم اشتراكك.', newsErr: 'تعذر الاشتراك. تحقق من البريد أو أعد المحاولة.',
    dup: 'هذا البريد مسجل مسبقاً.', loading: 'جارٍ التحميل…', empty: 'لا توجد منتجات حالياً.',
    loadErr: 'تعذر تحميل المنتجات. أعد المحاولة لاحقاً.', isNew: 'جديد', rights: 'جميع الحقوق محفوظة.',
    lang: 'Français', currency: 'د.م.' }
};

export const lang = store.get('lang', 'fr') === 'ar' ? 'ar' : 'fr';
export const t = (k) => dict[lang][k] ?? k;
export const pick = (row, field) => (lang === 'ar' && row[field + '_ar']) || row[field + '_fr'];
export const esc = (s) => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
export const mad = (n) => new Intl.NumberFormat(lang === 'ar' ? 'ar-MA' : 'fr-MA', { maximumFractionDigits: 0 }).format(n) + ' ' + t('currency');

document.documentElement.lang = lang;
document.documentElement.dir = lang === 'ar' ? 'rtl' : 'ltr';

// Panier (stocke en local ; les prix reels sont toujours recalcules par le serveur)
const KEY = 'drip_cart';
export const getCart = () => { try { const c = JSON.parse(store.get(KEY, '[]')); return Array.isArray(c) ? c : []; } catch { return []; } };
export const saveCart = (c) => { store.set(KEY, JSON.stringify(c)); const n = document.getElementById('cart-count'); if (n) n.textContent = cartCount(); };
export const cartCount = () => getCart().reduce((s, i) => s + i.qty, 0);

export function mountLayout(active) {
  const page = (href, key) => `<a href="${href}"${active === key ? ' aria-current="page"' : ''}>${t(key)}</a>`;
  document.getElementById('site-header').outerHTML = `
  <header class="site-header"><div class="wrap bar">
    <a class="logo" href="index.html">DRIP</a>
    <nav class="nav" aria-label="Navigation">${page('index.html', 'home')}${page('shop.html', 'shop')}${page('shop.html?cat=homme', 'men')}${page('shop.html?cat=femme', 'women')}${page('shop.html?cat=accessoires', 'accessories')}</nav>
    <div class="tools"><button id="lang-btn" type="button">${t('lang')}</button>
    <a href="cart.html">${t('cart')}<span class="count" id="cart-count">${cartCount()}</span></a></div>
  </div></header>`;
  document.getElementById('site-footer').outerHTML = `
  <footer class="site-footer"><div class="wrap"><div><strong>DRIP STORE</strong><br>© ${new Date().getFullYear()} ${t('rights')}</div>
  <div id="footer-contact"></div></div></footer>`;
  document.getElementById('lang-btn').addEventListener('click', () => { store.set('lang', lang === 'fr' ? 'ar' : 'fr'); location.reload(); });
  loadContact();
}

async function loadContact() {
  const { data } = await db.from('store_settings').select('phone,email,instagram').eq('id', 1).maybeSingle();
  const box = document.getElementById('footer-contact');
  if (!data || !box) return;
  const ig = data.instagram ? `<a href="${esc(data.instagram)}" rel="noopener">Instagram</a>` : '';
  const ph = data.phone ? `<a href="tel:${esc(data.phone)}">${esc(data.phone)}</a>` : '';
  const em = data.email ? `<a href="mailto:${esc(data.email)}">${esc(data.email)}</a>` : '';
  box.innerHTML = ig + ph + em;
}

export function productCard(p) {
  const img = (p.product_images || []).slice().sort((a, b) => a.position - b.position)[0];
  const sale = p.discount_price != null;
  const price = sale ? `${mad(p.discount_price)}<s>${mad(p.price)}</s>` : mad(p.price);
  return `<a class="card" href="product.html?slug=${encodeURIComponent(p.slug)}">
    <div class="ph">${img ? `<img src="${esc(img.url)}" alt="${esc(pick(p, 'name'))}" loading="lazy">` : ''}${p.is_new ? `<span class="badge">${t('isNew')}</span>` : ''}</div>
    <h3>${esc(pick(p, 'name'))}</h3><div class="price">${price}</div></a>`;
}
