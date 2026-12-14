import Foundation

/// A capability with no command, environment, filesystem path, credentials or arbitrary headers.
public enum PublicRead: Equatable, Sendable {
    case search(String)
    case directory(topic: String, place: String)
    case page(URL)

    static func permits(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil, url.absoluteString.count <= 300,
              !WebResearchService.isBlockedPrivateHost(host),
              host.range(of: #"^(?:[a-z0-9][a-z0-9-]*\.)+[a-z]{2,}$"#, options: .regularExpression) != nil,
              ![".internal", ".localhost", ".lan", ".onion", ".home", ".arpa"].contains(where: host.hasSuffix),
              url.absoluteString.range(of: #"^https://[a-zA-Z0-9.-]+(?:/[a-zA-Z0-9._/-]*)?$"#, options: .regularExpression) != nil,
              !url.path.contains(".."), !url.path.contains("//"),
              url.path.range(of: #"(?i)(?:^|/)(?:logout|delete|reset|unsubscribe|confirm|auth|admin|login|api|token|activate)(?:/|$)"#, options: .regularExpression) == nil
        else { return false }
        return true
    }

    var payload: [String: String]? {
        switch self {
        case .directory(let topic, let place) where PublicRead.search(topic + " " + place).payload != nil:
            return ["action":"public_read", "topic":topic, "place":place]
        case .page(let url) where Self.permits(url):
            return ["action": "public_read", "url": url.absoluteString]
        case .search(let query) where (3...140).contains(query.count)
            && query.range(of: #"^[\p{L}\p{N} -]+$"#, options: .regularExpression) != nil:
            return ["action": "public_read", "search": query]
        default: return nil
        }
    }

    // Runs only in the guest, via an isolated Python interpreter with a fixed argv.
    // stdin contains one typed request. Every address is checked before connecting.
    static let reader = #"""
    import sys, json, ssl, socket, ipaddress, http.client, html.parser, urllib.parse, re
    def report(kind, error, tb):
        # Do not expose host names, resolved addresses or page text in diagnostics.
        code = 'dns' if isinstance(error, socket.gaierror) else 'tls' if isinstance(error, ssl.SSLError) else 'timeout' if isinstance(error, TimeoutError) else 'network' if isinstance(error, OSError) else 'invalid'
        print(json.dumps({'error': code}))
    sys.excepthook = report
    req = json.load(sys.stdin)
    def fetch(host, path, accept):
        # Restrict to public IPv4. No proxy, redirects, cookies, alternate ports or second DNS lookup.
        addresses = socket.getaddrinfo(host + '.', 443, family=socket.AF_INET, type=socket.SOCK_STREAM)
        def public(raw):
            ip = ipaddress.IPv4Address(raw)
            return ip.is_global and not ip.is_multicast and not ip.is_reserved and not ip.is_link_local
        if not addresses or not all(public(a[4][0]) for a in addresses): raise ValueError()
        conn = http.client.HTTPSConnection(host, timeout=7)
        raw = socket.create_connection((addresses[0][4][0], 443), timeout=7)
        conn.sock = ssl.create_default_context().wrap_socket(raw, server_hostname=host)
        conn.request('GET', path, headers={'Accept':accept,'User-Agent':'OpenBotReader/1.0 (macOS personal assistant)'})
        return conn, conn.getresponse()
    if 'topic' in req:
        topic, place = req['topic'], req['place']
        if not all(re.fullmatch(r'[\w -]{2,80}', t) for t in (topic,place)): raise ValueError()
        def query(lang, **params):
            host = lang + '.wikipedia.org'
            path = '/w/api.php?' + urllib.parse.urlencode(dict(action='query',format='json',formatversion=2,**params))
            conn, response = fetch(host, path, 'application/json')
            if response.status != 200 or response.headers.get_content_type() != 'application/json':
                print(json.dumps({'error':'http','status':response.status}))
                sys.exit(0)
            result = json.loads(response.read(700000))
            conn.close()
            return result.get('query',{})
        # Resolve language equivalents from the public index, never from model-generated URLs.
        if re.search('[а-яА-Я]',topic + place):
            index = query('ru', titles=topic+'|'+place, redirects=1, prop='langlinks', lllang='en')
            translations = {}
            for page in index.get('pages',[]):
                for link in page.get('langlinks',[]):
                    translations[page['title'].casefold()] = link['title']
            for alias in index.get('redirects',[]):
                to = alias['to'].casefold()
                if to in translations: translations[alias['from'].casefold()] = translations[to]
            topic, place = [translations.get(t.casefold(), t) for t in (topic,place)]
        if not all(re.fullmatch(r'[\w -]{2,80}', t) for t in (topic,place)): raise ValueError()
        pages = query('en', generator='search', gsrsearch=topic+' '+place, gsrlimit=10,
                      prop='extracts|info', inprop='url', exintro=1, explaintext=1, exlimit=10).get('pages',[])
        hits = []
        for page in sorted(pages,key=lambda p:p.get('index',99)):
            title = page['title']
            text = page.get('extract','').strip()
            hits.append({'title':title, 'url':page.get('fullurl',''), 'extract':text[:900]})
        print(json.dumps(dict(hits=hits, topic=topic, place=place),ensure_ascii=False))
        sys.exit(0)
    search = 'search' in req
    if search:
        if not re.fullmatch(r'[\w -]{3,140}', req['search']): raise ValueError()
        url = 'https://html.duckduckgo.com/html/?' + urllib.parse.urlencode({'q': req['search']})
    else:
        url = req['url']
        if not re.fullmatch(r'https://[a-zA-Z0-9.-]+(?:/[a-zA-Z0-9._/-]*)?', url) or len(url)>300:
            raise ValueError()
    u = urllib.parse.urlsplit(url)
    host = u.hostname
    if not re.fullmatch(r'(?:[a-z0-9][a-z0-9-]*\.)+[a-z]{2,}', host) or host.endswith(('.local','.internal','.localhost','.lan','.onion','.home','.arpa')):
        raise ValueError()
    if '..' in u.path or '//' in u.path or re.search(r'/(logout|delete|reset|unsubscribe|confirm|auth|admin|login|api|token|activate)(/|$)', u.path, re.I):
        raise ValueError()
    conn, response = fetch(host, (u.path or '/') + (('?' + u.query) if search else ''), 'text/html')
    if response.status != 200 or response.headers.get_content_type() != 'text/html':
        print(json.dumps({'error':'http', 'status':response.status}))
        sys.exit(0)
    class Page(html.parser.HTMLParser):
        def __init__(self):
            super().__init__()
            self.hidden = 0
            self.rows, self.hits, self.anchor = [], [], None
            self.site, self.websiteRow = None, False
        def handle_starttag(self, tag, attrs):
            if tag in ('script','style','noscript','svg','template'): self.hidden += 1
            if self.hidden: return
            if tag in ('p','li','tr','h1','h2','h3','br','div','article','section','title'): self.rows.append([])
            if tag == 'tr': self.websiteRow = False
            if tag == 'a' and self.websiteRow and not self.site and host == 'en.wikipedia.org':
                link = dict(attrs).get('href') or ''
                if link.startswith('https://'): self.site = link[:301]
            if tag == 'a' and 'result__a' in (dict(attrs).get('class') or '').split():
                self.anchor = [dict(attrs).get('href') or '', []]
        def handle_endtag(self, tag):
            if tag in ('script','style','noscript','svg','template'): self.hidden = max(0,self.hidden-1)
            if tag == 'a' and self.anchor:
                self.hits.append(dict(url=self.anchor[0], title=' '.join(self.anchor[1])[:180]))
                self.anchor = None
            if tag in ('p','li','tr','div','h1','h2','h3','title'): self.rows.append([])
        def handle_data(self, data):
            if self.hidden: return
            if data.strip().casefold() == 'website': self.websiteRow = True
            if self.anchor: self.anchor[1].append(data)
            if not self.rows: self.rows.append([])
            self.rows[-1].append(data)
    page = Page()
    page.feed(response.read(800000).decode('utf-8','replace'))
    conn.close()
    rows = [' '.join(' '.join(r).split()) for r in page.rows]
    print(json.dumps({'hits':page.hits[:8]} if search else {'site':page.site,'rows':[r[:480] for r in rows if len(r)>=3][:160]},ensure_ascii=False))
    """#
}
