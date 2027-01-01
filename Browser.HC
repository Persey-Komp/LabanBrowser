// Browser.HC - text-mode web browser for Shrine (plain HTTP only)
// Usage: #include "~/Browser"   then   Browser;
#include "::/Adam/Net/Url"

#define BR_MAX_LINES 4000
#define BR_MAX_LINKS 600
#define BR_MAX_PAGE  0x100000
#define BR_HIST      64
#define BR_PROXY     TRUE   // go through proxy.py on the host (needed for HTTPS)

U8 *br_lines[BR_MAX_LINES], *br_url[BR_MAX_LINKS], *br_field[BR_MAX_LINKS];
U8 *br_hist[BR_HIST], *br_cur = NULL;
I64 br_nlines = 0, br_nlinks = 0, br_nhist = 0, br_top = 0, br_w = 76;
U8 br_line[2048], br_word[512];
I64 br_len = 0, br_col = 0, br_wlen = 0, br_wvis = 0;
class CBrStyle { I64 fg, bg, center, under, hide; };
class CBrRule {
  U8 tag[16];
  U8 cls[32];
  U8 id[32];
  I64 spec;
  CBrStyle st;
};
CBrStyle br_ss[64];
U8 br_sn[1024], br_blank[256], *br_img[BR_MAX_LINES];
CBrRule *br_rules[200];
I64 br_sp = 0, br_nrules = 0, br_nimg = 0, br_pagebg = -1, br_center = 0;
U8 *br_iurl[64], *br_ispr[64], *br_spr = NULL;
I64 br_irows[64], br_nicache = 0, br_rows = 0;
Bool br_useproxy = BR_PROXY, br_netdown = FALSE, br_noimg = FALSE;
U8 *br_action = NULL, *br_params = NULL, *br_text = NULL, *br_sel = NULL, *br_selval = NULL;

// ---------- layout ----------
U8 *BrSpaces(I64 n)
{
  MemSet(br_blank, ' ', 255);
  br_blank[255] = 0;
  if (n < 0) n = 0;
  if (n > 255) n = 255;
  return br_blank + 255 - n;
}

U0 BrNewLine()
{
  I64 pad = 0;
  U8 *a;
  br_line[br_len] = 0;
  if (br_center && br_col < br_w) pad = (br_w - br_col) / 2;
  if (br_nlines < BR_MAX_LINES) {
    if (br_pagebg >= 0) {
      a = MStrPrint("$$BG,%d$$%s$$BG$$%s", br_pagebg, BrSpaces(pad), br_line);
      br_lines[br_nlines++] = MStrPrint("%s$$BG,%d$$%s$$BG$$", a, br_pagebg,
                                        BrSpaces(br_w - br_col - pad));
      Free(a);
    }
    else
      br_lines[br_nlines++] = MStrPrint("%s%s", BrSpaces(pad), br_line);
  }
  br_len = 0;
  br_col = 0;
  br_center = 0;
}

U0 BrFlush()
{
  CBrStyle *st = &br_ss[br_sp];
  I64 fg = st->fg, bg = st->bg;
  Bool styled;
  if (!br_wlen) return;
  if (!st->hide) {
    if (br_col && br_col + br_wvis + 1 > br_w) BrNewLine;
    if (br_len + br_wlen + 80 >= sizeof(br_line)) BrNewLine;
    br_center = st->center;
    styled = fg >= 0 || bg >= 0 || st->under;
    if (styled) {
      if (bg < 0) bg = 15;
      if (fg < 0) fg = 0;
      if (fg == bg) {
        if (bg >= 7) fg = 0;
        else fg = 15;
      }
      StrPrint(br_line + br_len, "$$FG,%d$$$$BG,%d$$$$UL,%d$$", fg, bg, st->under);
      br_len += StrLen(br_line + br_len);
    }
    if (br_col) {
      br_line[br_len++] = ' ';
      br_col++;
    }
    MemCpy(br_line + br_len, br_word, br_wlen);
    br_len += br_wlen;
    br_col += br_wvis;
    if (styled) {
      StrCpy(br_line + br_len, "$$UL,0$$$$FG$$$$BG$$");
      br_len += StrLen(br_line + br_len);
    }
  }
  br_wlen = 0;
  br_wvis = 0;
}

U0 BrBreak(Bool blank=FALSE)
{
  BrFlush;
  if (br_col) BrNewLine;
  if (blank && br_nlines && br_lines[br_nlines-1][0]) BrNewLine;
}

U0 BrChar(I64 c)
{
  if (br_wlen > sizeof(br_word) - 4) BrFlush;
  if (c == 36) br_word[br_wlen++] = 36; // double it for DolDoc
  br_word[br_wlen++] = c;
  br_wvis++;
}

U0 BrText(U8 *s)
{
  while (*s) {
    if (*s <= ' ') BrFlush;
    else BrChar(*s);
    s++;
  }
}

// Clickable [n]: clicking types the number at the prompt
U0 BrMarker(U8 *url, U8 *field=NULL)
{
  if (br_nlinks >= BR_MAX_LINKS || br_ss[br_sp].hide) return;
  br_url[br_nlinks] = StrNew(url);
  if (field) br_field[br_nlinks] = StrNew(field);
  else br_field[br_nlinks] = NULL;
  br_nlinks++;
  BrFlush;
  if (br_col + 6 > br_w) BrNewLine;
  if (br_len + 64 >= sizeof(br_line)) BrNewLine;
  StrPrint(br_line + br_len, " $$MA,\"[%d]\",LM=\"%d\\n\"$$", br_nlinks, br_nlinks);
  br_len += StrLen(br_line + br_len);
  br_col += 6;
}

// ---------- strings and URLs ----------
I64 BrLower(I64 c)
{
  if (c >= 'A' && c <= 'Z') return c + 32;
  return c;
}

U8 *BrFindI(U8 *needle, U8 *hay)
{
  I64 n = StrLen(needle);
  while (*hay) {
    if (!StrNICmp(needle, hay, n)) return hay;
    hay++;
  }
  return NULL;
}

// Decodes one entity or byte at *pp and advances it
I64 BrDecode(U8 **pp)
{
  U8 *p = *pp, *semi;
  I64 c = *p;
  if (c == '&') {
    semi = StrFirstOcc(p, ";");
    if (semi && semi - p < 9) {
      c = 0;
      if (p[1] == '#') c = Str2I64(p + 2);
      else if (!StrNICmp(p, "&amp;", 5)) c = '&';
      else if (!StrNICmp(p, "&lt;", 4)) c = '<';
      else if (!StrNICmp(p, "&gt;", 4)) c = '>';
      else if (!StrNICmp(p, "&quot;", 6)) c = '"';
      else if (!StrNICmp(p, "&nbsp;", 6)) c = ' ';
      else if (!StrNICmp(p, "&ldquo;", 7) || !StrNICmp(p, "&rdquo;", 7)) c = '"';
      else if (!StrNICmp(p, "&lsquo;", 7) || !StrNICmp(p, "&rsquo;", 7)) c = '\'';
      else if (!StrNICmp(p, "&mdash;", 7) || !StrNICmp(p, "&ndash;", 7)) c = '-';
      else if (!StrNICmp(p, "&copy;", 6)) c = 'c';
      if (c) {
        *pp = semi + 1;
        if (c == 160) c = ' ';
        if (c > 126) c = '?';
        return c;
      }
      c = '&';
    }
  }
  p++;
  if (c >= 0xC0) { // collapse a UTF-8 sequence
    while (*p >= 0x80 && *p < 0xC0) p++;
    c = '?';
  }
  *pp = p;
  return c;
}

// Value of attribute in a tag body, or NULL if absent
U8 *BrAttr(U8 *a, U8 *want)
{
  U8 name[32], val[1024];
  I64 n, v, q, c;
  while (*a) {
    while (*a && (*a <= ' ' || *a == '/')) a++;
    n = 0;
    while (*a > ' ' && *a != '=' && *a != '/') {
      if (n < 31) name[n++] = BrLower(*a);
      a++;
    }
    name[n] = 0;
    while (*a && *a <= ' ') a++;
    v = 0;
    if (*a == '=') {
      a++;
      while (*a && *a <= ' ') a++;
      q = 0;
      if (*a == '"' || *a == '\'') q = *a++;
      while (*a && (q && *a != q || !q && *a > ' ')) {
        c = BrDecode(&a);
        if (v < 1023) val[v++] = c;
      }
      if (q && *a) a++;
    }
    val[v] = 0;
    if (!StrCmp(name, want)) return StrNew(val);
  }
  return NULL;
}

U8 *BrEncode(U8 *s)
{
  U8 *res = MAlloc(StrLen(s) * 3 + 1), *d = res, *hex = "0123456789ABCDEF";
  I64 c;
  while (c = *s++) {
    if (c >= '0' && c <= '9' || BrLower(c) >= 'a' && BrLower(c) <= 'z' ||
        c == '-' || c == '.' || c == '_')
      *d++ = c;
    else if (c == ' ')
      *d++ = '+';
    else {
      *d++ = '%';
      *d++ = hex[c / 16];
      *d++ = hex[c % 16];
    }
  }
  *d = 0;
  return res;
}

// Makes href absolute. https is downgraded to http. NULL = unusable.
U8 *BrResolve(U8 *base, U8 *href)
{
  U8 *b, *res, *p, *path, *d, *s;
  while (*href && *href <= ' ') href++;
  if (!*href || *href == '#') return NULL;
  p = href;
  while (*p && *p != ':' && *p != '/' && *p != '?') p++;
  if (*p == ':' && StrNICmp(href, "http://", 7) && StrNICmp(href, "https://", 8))
    return NULL; // mailto:, javascript:, ...
  b = StrNew(base);
  if (s = StrFirstOcc(b, "?")) *s = 0;
  path = StrFirstOcc(b + 7, "/");
  if (!StrNICmp(href, "http://", 7))
    res = StrNew(href);
  else if (!StrNICmp(href, "https://", 8))
    res = MStrPrint("http://%s", href + 8);
  else if (href[0] == '/' && href[1] == '/')
    res = MStrPrint("http:%s", href);
  else if (*href == '?')
    res = MStrPrint("%s%s", b, href);
  else if (*href == '/') {
    if (path) *path = 0;
    res = MStrPrint("%s%s", b, href);
  }
  else {
    p = StrLastOcc(path, "/");
    p[1] = 0;
    while (!StrNCmp(href, "../", 3) || !StrNCmp(href, "./", 2)) {
      if (href[1] == '.') {
        if (p > path) {
          *p = 0;
          p = StrLastOcc(path, "/");
          p[1] = 0;
        }
        href += 3;
      }
      else
        href += 2;
    }
    res = MStrPrint("%s%s", b, href);
  }
  Free(b);
  if (p = StrFirstOcc(res, "#")) *p = 0;
  if (!StrFirstOcc(res + 7, "/")) {
    p = MStrPrint("%s/", res);
    Free(res);
    res = p;
  }
  d = MAlloc(StrLen(res) * 3 + 1);
  p = d;
  s = res;
  while (*s) {
    if (*s == ' ') {
      StrCpy(p, "%20");
      p += 3;
    }
    else if (*s >= ' ')
      *p++ = *s;
    s++;
  }
  *p = 0;
  Free(res);
  return d;
}

// ---------- forms ----------
U0 BrParam(U8 *name, U8 *val)
{
  U8 *n, *v, *t;
  if (!br_params || !name) return;
  n = BrEncode(name);
  if (val) v = BrEncode(val);
  else v = StrNew("");
  t = MStrPrint("%s%s=%s&", br_params, n, v);
  Free(br_params);
  br_params = t;
  Free(n);
  Free(v);
}

U0 BrEndForm()
{
  U8 *u;
  if (br_action) {
    u = MStrPrint("%s?%s", br_action, br_params);
    BrText(" Submit");
    if (br_text) {
      BrText(" text:");
      BrMarker(u, br_text);
    }
    else
      BrMarker(u, "");
    BrBreak;
    Free(u);
  }
  Free(br_action);
  Free(br_params);
  Free(br_text);
  br_action = NULL;
  br_params = NULL;
  br_text = NULL;
}

// ---------- network ----------
I64 BrConnectProxy()
{
  sockaddr_in addr;
  I64 sock = socket(AF_INET, SOCK_STREAM);
  if (sock < 0) return sock;
  addr.sin_family = AF_INET;
  addr.sin_port = htons(8080);
  // the host as seen from a libvirt NAT VM: 192.168.122.1
  addr.sin_addr.s_addr = 192 | 168 << 8 | 122 << 16 | 1 << 24;
  if (connect(sock, &addr, sizeof(addr)) < 0) {
    close(sock);
    return -1;
  }
  return sock;
}

// Reads until the server closes, so Content-Length is not needed.
U8 *BrDownload(U8 *url, I64 *len_out)
{
  I64 tries;
  U8 host[256], *path, *p, *req, *data, junk[1024];
  I64 port = 80, n, sock, got, len = 0;
  path = StrFirstOcc(url + 7, "/");
  n = path - (url + 7);
  if (n > 255) return NULL;
  MemCpy(host, url + 7, n);
  host[n] = 0;
  if (p = StrFirstOcc(host, ":")) {
    *p = 0;
    port = Str2I64(p + 1);
  }
  sock = 0;
  if (br_useproxy) {
    for (tries = 0; tries < 3 && sock <= 0; tries++)
      sock = BrConnectProxy;
    if (sock <= 0) {
      br_useproxy = FALSE; // only until the next page load
      "Proxy unreachable, connecting directly.\n";
    }
  }
  if (sock > 0)
    path = url; // a proxy takes the full address
  else
    sock = create_connection(host, port);
  if (sock <= 0) return NULL;
  req = MStrPrint("GET %s HTTP/1.0\r\nHost: %s\r\nUser-Agent: ShrineBrowser/1.0\r\n"
                  "Connection: close\r\n\r\n", path, host);
  sendString(sock, req, 0);
  Free(req);
  data = MAlloc(BR_MAX_PAGE + 1);
  while (len < BR_MAX_PAGE) {
    n = BR_MAX_PAGE - len;
    if (n > 4096) n = 4096;
    got = recv(sock, data + len, n, 0);
    if (got <= 0) break;
    len += got;
  }
  // drain the rest: Shrine's close() can hang if data is still coming
  if (len == BR_MAX_PAGE)
    while (recv(sock, junk, sizeof(junk), 0) > 0);
  close(sock);
  data[len] = 0;
  *len_out = len;
  return data;
}

// Follows redirects. Returns the final URL (caller frees) or NULL.
U8 *BrFetch(U8 *address, U8 **data, U8 **body, I64 *blen)
{
  U8 *url = StrNew(address), *d, *b, *p, *z, *loc;
  I64 len, status, hops = 0;
  while (url && hops++ < 6) {
    d = BrDownload(url, &len);
    if (!d) {
      "No connection to that site.\n";
      br_netdown = TRUE;
      goto fail;
    }
    if (b = StrFind("\r\n\r\n", d)) {
      *b = 0;
      b += 4;
    }
    else
      b = d + len;
    status = 0;
    if (p = StrFirstOcc(d, " ")) status = Str2I64(p + 1);
    if (status >= 300 && status < 400 && (p = BrFindI("\nlocation:", d))) {
      p += 10;
      while (*p == ' ') p++;
      z = p;
      while (*z && *z != '\r' && *z != '\n') z++;
      *z = 0;
      loc = BrResolve(url, p);
      Free(d);
      if (loc && !StrCmp(loc, url)) {
        Free(loc);
        "This site requires HTTPS, which is not supported.\n";
        goto fail;
      }
      Free(url);
      url = loc;
    }
    else {
      *data = d;
      *body = b;
      *blen = len - (b - d);
      return url;
    }
  }
fail:
  Free(url);
  return NULL;
}

// ---------- colors and CSS ----------
I64 BrNearest(I64 r, I64 g, I64 b)
{
  I64 i, v, cr, cg, cb, d, best = 0, bd = 1000000;
  for (i = 0; i < 16; i++) {
    v = 0;
    if (i >= 8) v = 0x55;
    cr = v;
    cg = v;
    cb = v;
    if (i & 4) cr += 0xAA;
    if (i & 2) cg += 0xAA;
    if (i & 1) cb += 0xAA;
    if (i == 6) cg = 0x55;
    d = (r - cr) * (r - cr) + (g - cg) * (g - cg) + (b - cb) * (b - cb);
    if (d < bd) {
      bd = d;
      best = i;
    }
  }
  return best;
}

// #rgb, #rrggbb or one of the 16 HTML color names, else -1
I64 BrColor(U8 *v)
{
  U8 *names = "black navy green teal maroon purple olive silver "
              "gray blue lime aqua red fuchsia yellow white ", *z;
  I64 n, i = 0, len;
  if (*v == '#') v++;
  else {
    while (*names) {
      z = StrFirstOcc(names, " ");
      len = z - names;
      if (!StrNICmp(v, names, len)) return i;
      names = z + 1;
      i++;
    }
  }
  n = Str2I64(v, 16, &z);
  if (z - v == 3)
    return BrNearest(((n >> 8) & 15) * 17, ((n >> 4) & 15) * 17, (n & 15) * 17);
  if (z - v == 6)
    return BrNearest((n >> 16) & 255, (n >> 8) & 255, n & 255);
  return -1;
}

U0 BrDecls(CBrStyle *st, U8 *d, U8 *z)
{
  U8 prop[24], val[48];
  I64 n, m;
  while (d < z) {
    n = 0;
    m = 0;
    while (d < z && *d != ':' && *d != ';') {
      if (*d > ' ' && n < 23) prop[n++] = BrLower(*d);
      d++;
    }
    if (d < z && *d == ':') {
      d++;
      while (d < z && *d != ';') {
        if (*d > ' ' && m < 47) val[m++] = BrLower(*d);
        d++;
      }
    }
    d++;
    prop[n] = 0;
    val[m] = 0;
    if (!StrCmp(prop, "color")) st->fg = BrColor(val);
    else if (!StrCmp(prop, "background") || !StrCmp(prop, "background-color"))
      st->bg = BrColor(val);
    else if (!StrCmp(prop, "text-align")) st->center = !StrNCmp(val, "center", 6);
    else if (!StrCmp(prop, "text-decoration"))
      st->under = !StrNCmp(val, "underline", 9);
    else if (!StrCmp(prop, "display")) st->hide = !StrNCmp(val, "none", 4);
    else if (!StrCmp(prop, "visibility")) st->hide = !StrNCmp(val, "hidden", 6);
  }
}

U8 *BrName(U8 *s, U8 *dst, I64 max)
{
  I64 n = 0, c;
  while (c = BrLower(*s)) {
    if (!(c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '-' || c == '_'))
      break;
    if (n < max - 1) dst[n++] = c;
    s++;
  }
  dst[n] = 0;
  return s;
}

// Selectors: tag, .class, #id and combinations. Others are ignored.
U0 BrRule(U8 *s, U8 *d, U8 *z)
{
  CBrRule *r;
  U8 pseudo[16];
  I64 i;
  if (br_nrules >= 200) return;
  r = CAlloc(sizeof(CBrRule));
  while (*s && *s <= ' ') s++;
  s = BrName(s, r->tag, 16);
  pseudo[0] = 0;
  while (*s == '.' || *s == '#' || *s == ':') {
    if (*s == '.') s = BrName(s + 1, r->cls, 32);
    else if (*s == '#') s = BrName(s + 1, r->id, 32);
    else s = BrName(s + 1, pseudo, 16);
  }
  while (*s && *s <= ' ') s++;
  if (*s || *pseudo && StrCmp(pseudo, "link") ||
      !*r->tag && !*r->cls && !*r->id) {
    Free(r);
    return;
  }
  if (*r->tag) r->spec = 1;
  if (*r->cls) r->spec += 10;
  if (*r->id) r->spec += 100;
  r->st.fg = -1;
  r->st.bg = -1;
  r->st.center = -1;
  r->st.under = -1;
  r->st.hide = -1;
  BrDecls(&r->st, d, z);
  i = br_nrules++;
  while (i && br_rules[i-1]->spec > r->spec) {
    br_rules[i] = br_rules[i-1];
    i--;
  }
  br_rules[i] = r;
}

U0 BrSheet(U8 *s, I64 len)
{
  U8 *buf = MAlloc(len + 1), *p, *q, *z, *sel, *comma;
  I64 depth;
  MemCpy(buf, s, len);
  buf[len] = 0;
  while (p = StrFind("/*", buf)) {
    if (q = StrFind("*/", p + 2)) q += 2;
    else q = p + StrLen(p);
    MemSet(p, ' ', q - p);
  }
  while (p = StrFind("<!--", buf)) MemSet(p, ' ', 4);
  while (p = StrFind("-->", buf)) MemSet(p, ' ', 3);
  p = buf;
  while (q = StrFirstOcc(p, "{")) {
    *q = 0;
    if (StrFirstOcc(p, "@")) { // skip the whole at-block
      depth = 1;
      q++;
      while (*q && depth) {
        if (*q == '{') depth++;
        if (*q == '}') depth--;
        q++;
      }
      p = q;
    }
    else {
      if (!(z = StrFirstOcc(q + 1, "}"))) break;
      sel = p;
      while (sel) {
        if (comma = StrFirstOcc(sel, ",")) *comma++ = 0;
        BrRule(sel, q + 1, z);
        sel = comma;
      }
      p = z + 1;
    }
  }
  Free(buf);
}

Bool BrHasWord(U8 *list, U8 *w)
{
  U8 name[32];
  while (list && *list) {
    list = BrName(list, name, 32);
    if (!StrCmp(name, w)) return TRUE;
    if (*list) list++;
  }
  return FALSE;
}

// Maintains the style stack that implements the cascade
U0 BrStyleTag(U8 *t, Bool closing, U8 *a)
{
  CBrStyle *st, *old = &br_ss[br_sp];
  CBrRule *r;
  U8 *cls, *id, *v;
  I64 i;
  if (!StrCmp(t, "br") || !StrCmp(t, "img") || !StrCmp(t, "input") ||
      !StrCmp(t, "hr") || !StrCmp(t, "meta") || !StrCmp(t, "link") ||
      !StrCmp(t, "area") || !StrCmp(t, "frame") || !StrCmp(t, "base") || *t == '!')
    return;
  if (closing) {
    for (i = br_sp; i > 0; i--)
      if (!StrCmp(br_sn + i * 16, t)) {
        st = &br_ss[i-1];
        if (st->fg != old->fg || st->bg != old->bg || st->hide != old->hide ||
            st->under != old->under)
          BrFlush;
        br_sp = i - 1;
        return;
      }
    return;
  }
  if (br_sp && !StrCmp(br_sn + br_sp * 16, t) && (!StrCmp(t, "p") ||
      !StrCmp(t, "li") || !StrCmp(t, "tr") || !StrCmp(t, "td")))
    br_sp--;
  if (br_sp >= 63) return;
  st = &br_ss[br_sp+1];
  MemCpy(st, &br_ss[br_sp], sizeof(CBrStyle));
  if (*t == 'h' && t[1] >= '1' && t[1] <= '6') st->fg = 4;
  if (!StrCmp(t, "a")) st->fg = 1;
  if (!StrCmp(t, "center")) st->center = 1;
  if (v = BrAttr(a, "align")) st->center = !StrICmp(v, "center");
  Free(v);
  if (!StrCmp(t, "body")) {
    if (v = BrAttr(a, "bgcolor")) st->bg = BrColor(v);
    Free(v);
    if (v = BrAttr(a, "text")) st->fg = BrColor(v);
    Free(v);
  }
  if (!StrCmp(t, "font")) {
    if (v = BrAttr(a, "color")) st->fg = BrColor(v);
    Free(v);
  }
  cls = BrAttr(a, "class");
  id = BrAttr(a, "id");
  for (i = 0; i < br_nrules; i++) {
    r = br_rules[i];
    if ((!*r->tag || !StrCmp(r->tag, t)) &&
        (!*r->cls || BrHasWord(cls, r->cls)) &&
        (!*r->id || id && !StrICmp(id, r->id))) {
      if (r->st.fg >= 0) st->fg = r->st.fg;
      if (r->st.bg >= 0) st->bg = r->st.bg;
      if (r->st.center >= 0) st->center = r->st.center;
      if (r->st.under >= 0) st->under = r->st.under;
      if (r->st.hide >= 0) st->hide = r->st.hide;
    }
  }
  if (v = BrAttr(a, "style")) BrDecls(st, v, v + StrLen(v));
  Free(v);
  Free(cls);
  Free(id);
  if (st->fg != old->fg || st->bg != old->bg || st->hide != old->hide ||
      st->under != old->under)
    BrFlush;
  if (!StrCmp(t, "body")) br_pagebg = st->bg;
  StrCpy(br_sn + (br_sp + 1) * 16, t);
  br_sp++;
}

// ---------- GIF images (first frame) ----------
U0 BrGif(U8 *d, I64 len)
{
  U8 *p = d + 13, *z = d + len, *pal = NULL, *pix, *stack, *suf, *spr, map[256];
  U16 *pre;
  I64 w, h, f, trans = -1, i, x, y, pass, row, n, k = 0, total, min, clear,
      size, next, prev = -1, first, code, c, bits = 0, nbits = 0, blk = 0,
      scale, mw, dw, dh;
  I64 *rows;
  CDC *dc;
  if (len < 20) return;
  if (d[10] & 0x80) {
    pal = p;
    p += 3 * (2 << (d[10] & 7));
  }
  while (p + 10 < z && *p == 0x21) { // extensions
    if (p[1] == 0xF9 && (p[3] & 1)) trans = p[6];
    p += 2;
    while (p < z && *p) p += *p + 1;
    p++;
  }
  if (p + 11 >= z || *p != 0x2C) return;
  w = p[5] + p[6] * 256;
  h = p[7] + p[8] * 256;
  f = p[9];
  p += 10;
  if (f & 0x80) {
    pal = p;
    p += 3 * (2 << (f & 7));
  }
  if (!pal || p >= z || w < 8 || h < 8 || w > 2048 || h > 2048) return;
  min = *p++;
  if (min < 2 || min > 8) return;
  for (i = 0; i < (z - pal) / 3 && i < 256; i++)
    map[i] = BrNearest(pal[i*3], pal[i*3+1], pal[i*3+2]);
  if (trans >= 0) map[trans] = 0xFF; // TempleOS transparent
  total = w * h;
  pix = CAlloc(total);
  pre = MAlloc(4096 * sizeof(U16));
  suf = MAlloc(4096);
  stack = MAlloc(4097);
  clear = 1 << min;
  size = min + 1;
  next = clear + 2;
  while (k < total) {
    while (nbits < size) {
      if (!blk) {
        if (p >= z || !(blk = *p++)) goto draw;
      }
      if (p >= z) goto draw;
      c = *p++;
      bits |= c << nbits;
      nbits += 8;
      blk--;
    }
    code = bits & ((1 << size) - 1);
    bits >>= size;
    nbits -= size;
    if (code == clear) {
      size = min + 1;
      next = clear + 2;
      prev = -1;
    }
    else if (code == clear + 1 || code > next || prev < 0 && code > clear)
      goto draw;
    else {
      n = 0;
      c = code;
      if (prev >= 0 && code == next) {
        stack[n++] = first;
        c = prev;
      }
      while (c > clear && n < 4096) {
        stack[n++] = suf[c];
        c = pre[c];
      }
      first = c;
      stack[n++] = c;
      if (prev >= 0 && next < 4096) {
        pre[next] = prev;
        suf[next] = first;
        next++;
        if (next == (1 << size) && size < 12) size++;
      }
      prev = code;
      while (n && k < total)
        pix[k++] = stack[--n];
    }
  }
draw:
  // row order, which differs for interlaced files
  rows = MAlloc(h * sizeof(I64));
  n = 0;
  if (f & 0x40) {
    for (pass = 0; pass < 4; pass++) {
      row = 0;
      i = 8;
      if (pass) {
        row = 8 >> pass;
        i = 16 >> pass;
      }
      while (row < h) {
        rows[row] = n++;
        row += i;
      }
    }
  }
  else
    for (i = 0; i < h; i++) rows[i] = i;
  mw = br_w * 8;
  scale = MaxI64((w + mw - 1) / mw, (h + 239) / 240);
  dw = w / scale;
  dh = h / scale;
  if (dw && dh) {
    dc = DCNew(dw, dh);
    for (y = 0; y < dh; y++)
      for (x = 0; x < dw; x++)
        dc->body[y * dc->width_internal + x] = map[pix[rows[y*scale] * w + x*scale]];
    br_spr = DC2Sprite(dc);
    br_rows = (dh + 7) / 8;
    DCDel(dc);
  }
  Free(rows);
  Free(pix);
  Free(pre);
  Free(suf);
  Free(stack);
}

// Downloads each image once per page. TRUE if nothing else is needed.
Bool BrImage(U8 *address)
{
  U8 *url, *data, *body;
  I64 blen, i, j;
  for (i = 0; i < br_nicache; i++)
    if (!StrCmp(br_iurl[i], address)) break;
  if (i == br_nicache) {
    if (br_netdown || br_nicache >= 64) return FALSE;
    br_spr = NULL;
    br_rows = 0;
    if (url = BrFetch(address, &data, &body, &blen)) {
      if (!StrNCmp(body, "GIF8", 4)) BrGif(body, blen);
      Free(data);
      Free(url);
    }
    br_iurl[i] = StrNew(address);
    br_ispr[i] = br_spr;
    br_irows[i] = br_rows;
    br_nicache++;
  }
  if (!br_ispr[i]) return FALSE;
  BrBreak;
  if (br_nlines + br_irows[i] < BR_MAX_LINES) {
    br_img[br_nlines] = br_ispr[i];
    for (j = 0; j < br_irows[i]; j++) br_lines[br_nlines++] = StrNew("");
  }
  return TRUE;
}

// ---------- HTML ----------
U0 BrCss(U8 *address)
{
  U8 *url, *data, *body;
  I64 blen;
  if (br_netdown) return;
  if (url = BrFetch(address, &data, &body, &blen)) {
    BrSheet(body, blen);
    Free(data);
    Free(url);
  }
}

U0 BrTag(U8 *t, Bool closing, U8 *a)
{
  U8 *v = NULL, *u = NULL, *name, *type;
  if (!StrCmp(t, "br") || !StrCmp(t, "tr") || !StrCmp(t, "div") || !StrCmp(t, "center") ||
      !StrCmp(t, "ul") || !StrCmp(t, "ol") || !StrCmp(t, "dt") || !StrCmp(t, "dd") ||
      !StrCmp(t, "table"))
    BrBreak;
  else if (!StrCmp(t, "p") || !StrCmp(t, "blockquote"))
    BrBreak(TRUE);
  else if (*t == 'h' && t[1] >= '1' && t[1] <= '6') {
    BrBreak(TRUE);
  }
  else if (!StrCmp(t, "hr")) {
    BrBreak;
    BrText("----------------------------------------");
    BrBreak;
  }
  else if (!StrCmp(t, "li") && !closing) {
    BrBreak;
    BrText("*");
  }
  else if (!StrCmp(t, "td") || !StrCmp(t, "th"))
    BrFlush;
  else if (!StrCmp(t, "form")) {
    BrEndForm;
    if (!closing) {
      v = BrAttr(a, "method");
      if (v && !StrICmp(v, "post"))
        BrText("(POST form: not supported)");
      else {
        u = BrAttr(a, "action");
        if (u && *u) br_action = BrResolve(br_cur, u);
        else br_action = BrResolve(br_cur, br_cur);
        if (br_action) {
          if (name = StrFirstOcc(br_action, "?")) *name = 0;
          br_params = StrNew("");
        }
      }
    }
  }
  else if (closing) {
    if (!StrCmp(t, "select")) {
      BrParam(br_sel, br_selval);
      Free(br_sel);
      Free(br_selval);
      br_sel = NULL;
      br_selval = NULL;
    }
  }
  else if (!StrCmp(t, "a") || !StrCmp(t, "area")) {
    if (v = BrAttr(a, "href"))
      if (u = BrResolve(br_cur, v))
        BrMarker(u);
  }
  else if (!StrCmp(t, "frame") || !StrCmp(t, "iframe")) {
    if (v = BrAttr(a, "src"))
      if (u = BrResolve(br_cur, v)) {
        BrBreak;
        BrText("Frame:");
        BrMarker(u);
        BrText(v);
        BrBreak;
      }
  }
  else if (!StrCmp(t, "img")) {
    if (!br_ss[br_sp].hide) {
      if ((v = BrAttr(a, "src")) && !br_noimg) u = BrResolve(br_cur, v);
      if (!u || !BrImage(u)) {
        name = BrAttr(a, "alt");
        BrText(" [");
        if (name && *name) BrText(name);
        else BrText("img");
        BrText("]");
        Free(name);
      }
    }
  }
  else if (!StrCmp(t, "link")) {
    v = BrAttr(a, "rel");
    name = BrAttr(a, "href");
    if (v && name && !StrICmp(v, "stylesheet"))
      if (u = BrResolve(br_cur, name)) BrCss(u);
    Free(v);
    Free(name);
    v = NULL;
  }
  else if (!StrCmp(t, "input")) {
    name = BrAttr(a, "name");
    type = BrAttr(a, "type");
    v = BrAttr(a, "value");
    if (!type || !StrICmp(type, "text") || !StrICmp(type, "search")) {
      if (name && br_params && !br_text) br_text = StrNew(name);
      else BrParam(name, v);
    }
    else if (!StrICmp(type, "radio") || !StrICmp(type, "checkbox")) {
      if (u = BrAttr(a, "checked")) {
        if (v) BrParam(name, v);
        else BrParam(name, "on");
      }
    }
    else if (!StrICmp(type, "hidden"))
      BrParam(name, v);
    Free(name);
    Free(type);
  }
  else if (!StrCmp(t, "select")) {
    Free(br_sel);
    br_sel = BrAttr(a, "name");
  }
  else if (!StrCmp(t, "option") && br_sel) {
    u = BrAttr(a, "selected");
    if (u || !br_selval) {
      Free(br_selval);
      br_selval = BrAttr(a, "value");
    }
  }
  Free(u);
  Free(v);
}

U0 BrRender(U8 *p, Bool plain)
{
  U8 t[16], *e, *a, close_tag[20];
  I64 n, c, q;
  Bool closing, pre = plain;
  while (*p) {
    if (!plain && *p == '<' && !StrNCmp(p, "<!--", 4)) {
      if (e = StrFind("-->", p + 4)) p = e + 3;
      else p += StrLen(p);
    }
    else if (!plain && *p == '<' && (p[1] == '/' || p[1] == '!' ||
             BrLower(p[1]) >= 'a' && BrLower(p[1]) <= 'z')) {
      p++;
      closing = FALSE;
      if (*p == '/') {
        closing = TRUE;
        p++;
      }
      n = 0;
      while (*p > ' ' && *p != '>' && *p != '/') {
        if (n < 15) t[n++] = BrLower(*p);
        p++;
      }
      t[n] = 0;
      e = p;
      q = 0;
      while (*e && (q || *e != '>')) {
        if (q) {
          if (*e == q) q = 0;
        }
        else if ((*e == '"' || *e == '\'') && e[-1] == '=')
          q = *e;
        e++;
      }
      a = MAlloc(e - p + 1);
      MemCpy(a, p, e - p);
      a[e - p] = 0;
      p = e;
      if (*p) p++;
      if (!closing && (!StrCmp(t, "script") || !StrCmp(t, "style"))) {
        StrPrint(close_tag, "</%s", t);
        if (!(e = BrFindI(close_tag, p))) e = p + StrLen(p);
        if (t[1] == 't') BrSheet(p, e - p);
        p = e;
      }
      else if (!StrCmp(t, "pre")) {
        BrBreak;
        pre = !closing;
      }
      else {
        BrTag(t, closing, a);
        BrStyleTag(t, closing, a);
      }
      Free(a);
    }
    else if (pre && *p == '\n') {
      BrFlush;
      BrNewLine;
      p++;
    }
    else if (*p <= ' ') {
      if (pre && *p == ' ') BrChar(' ');
      else if (*p != '\r') BrFlush;
      p++;
    }
    else {
      if (plain) c = *p++;
      else c = BrDecode(&p);
      if (br_sel) {
      } // hide option labels
      else if (c <= ' ') BrFlush;
      else BrChar(c);
    }
  }
  BrEndForm;
  BrBreak;
}

U0 BrClearPage()
{
  while (br_nlines) {
    br_nlines--;
    Free(br_lines[br_nlines]);
    br_img[br_nlines] = NULL;
  }
  while (br_nrules) Free(br_rules[--br_nrules]);
  while (br_nicache) {
    br_nicache--;
    Free(br_iurl[br_nicache]);
    Free(br_ispr[br_nicache]);
  }
  br_sp = 0;
  br_pagebg = -1;
  br_center = 0;
  MemSet(br_ss, 0, sizeof(CBrStyle));
  br_ss[0].fg = -1;
  br_ss[0].bg = -1;
  while (br_nlinks) {
    br_nlinks--;
    Free(br_url[br_nlinks]);
    Free(br_field[br_nlinks]);
  }
  br_len = 0;
  br_col = 0;
  br_wlen = 0;
  br_wvis = 0;
  br_top = 0;
  Free(br_sel);
  Free(br_selval);
  br_sel = NULL;
  br_selval = NULL;
}

Bool BrLoad(U8 *address, Bool remember=TRUE)
{
  U8 *first, *url = NULL, *data, *body, *p;
  I64 blen;
  Bool plain = FALSE;
  if (!StrNICmp(address, "http://", 7) || !StrNICmp(address, "https://", 8))
    first = BrResolve("http://x/", address);
  else {
    p = MStrPrint("http://%s", address);
    first = BrResolve("http://x/", p);
    Free(p);
  }
  "Loading...\n";
  br_netdown = FALSE;
  br_useproxy = BR_PROXY;
  if (first) url = BrFetch(first, &data, &body, &blen);
  Free(first);
  if (!url) {
    "Could not load the page.\n";
    return FALSE;
  }
  if (remember && br_cur && br_nhist < BR_HIST)
    br_hist[br_nhist++] = StrNew(br_cur);
  Free(br_cur);
  br_cur = url;
  BrClearPage;
  if (p = BrFindI("\ncontent-type:", data)) {
    p += 14;
    while (*p == ' ') p++;
    plain = !StrNICmp(p, "text/plain", 10);
    if (StrNICmp(p, "text/", 5)) body = "(Not a text page. Use Wget to save it.)";
  }
  BrRender(body, plain);
  Free(data);
  return TRUE;
}

// ---------- UI ----------
U0 BrShow()
{
  I64 i, h = Fs->win_height - 5;
  U8 *s, title[512];
  I64 n = 0;
  if (h < 10) h = 10;
  DocClear;
  s = br_cur;
  while (s && *s && n < 500) {
    if (*s == 36) title[n++] = 36;
    title[n++] = *s++;
  }
  title[n] = 0;
  "$$FG,8$$%s  (line %d of %d)$$FG$$\n", title, br_top + 1, br_nlines;
  for (i = br_top; i < br_nlines && i < br_top + h; i++)
  {
    if (br_img[i]) DocSprite(, br_img[i]);
    "%s\n", br_lines[i];
  }
  "$$FG,8$$number=link  Enter=more  u=up  b=back  r=reload  i=images  q=quit  or type a URL$$FG$$\n";
}

U0 Browser(U8 *home="http://theoldnet.com/")
{
  U8 *cmd, *q, *enc, *u, *end;
  I64 k, h;
  Bool done = FALSE, ok;
  SocketInit();
  br_w = Fs->win_width - 4;
  ok = BrLoad(home);
  if (ok) BrShow;
  while (!done) {
    cmd = GetStr("> ");
    h = Fs->win_height - 5;
    if (h < 10) h = 10;
    k = Str2I64(cmd, 10, &end);
    ok = TRUE;
    if (!*cmd) {
      if (br_top + h < br_nlines) br_top += h;
    }
    else if (!StrCmp(cmd, "q"))
      done = TRUE;
    else if (!StrCmp(cmd, "u")) {
      br_top -= h;
      if (br_top < 0) br_top = 0;
    }
    else if (!StrCmp(cmd, "b")) {
      if (br_nhist) {
        u = br_hist[--br_nhist];
        ok = BrLoad(u, FALSE);
        Free(u);
      }
    }
    else if (!StrCmp(cmd, "i")) {
      br_noimg = !br_noimg;
      if (br_noimg) "Images off. Press r to reload.\n";
      else "Images on. Press r to reload.\n";
      ok = FALSE;
    }
    else if (!StrCmp(cmd, "r")) {
      if (br_cur) {
        u = StrNew(br_cur);
        ok = BrLoad(u, FALSE);
        Free(u);
      }
    }
    else if (!*end && (k <= 0 || k > br_nlinks)) {
      "No such link.\n";
      ok = FALSE;
    }
    else if (!*end) {
      if (br_field[k-1] && *br_field[k-1]) {
        q = GetStr("Text to send: ");
        enc = BrEncode(q);
        u = MStrPrint("%s%s=%s", br_url[k-1], br_field[k-1], enc);
        Free(q);
        Free(enc);
      }
      else
        u = StrNew(br_url[k-1]);
      ok = BrLoad(u);
      Free(u);
    }
    else
      ok = BrLoad(cmd);
    Free(cmd);
    if (ok && !done) BrShow;
  }
}
