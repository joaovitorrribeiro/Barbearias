"""Testes das telas (sobre a demonstração, com o mesmo código do app)."""
import functools, http.server, threading, json, sys
from playwright.sync_api import sync_playwright

PASTA = "/tmp/claude-0/-home-claude/3ce4b03c-d1bd-58c9-ba79-2b57b4e6e2ee/scratchpad/testes/telas/"
import os; os.makedirs(PASTA, exist_ok=True)
FONTE = "@font-face{font-family:'Saira Condensed';src:local('DejaVu Sans Condensed Bold');font-weight:600 800}"
class Q(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a): pass
srv = http.server.ThreadingHTTPServer(("127.0.0.1", 8780), functools.partial(Q, directory="/home/claude/demo"))
threading.Thread(target=srv.serve_forever, daemon=True).start()
B = "http://127.0.0.1:8780/"
res = []
def ok(nome, cond, det=""):
    res.append((cond, nome, det)); print(("PASSOU " if cond else "FALHOU ") + nome + (f" → {det}" if det else ""))

def ctx_de(b, w=390, h=844, escuro=False, celular=True):
    c = b.new_context(viewport={"width": w, "height": h}, device_scale_factor=2 if celular else 1, is_mobile=celular, has_touch=celular,
                      color_scheme="dark" if escuro else "light")
    c.route("https://fonts.googleapis.com/**", lambda r: r.fulfill(status=200, content_type="text/css", body=FONTE))
    return c

def pagina(c):
    pg = c.new_page(); erros = []
    pg.on("pageerror", lambda e: erros.append(str(e)))
    pg.on("dialog", lambda d: (erros.append("DIALOGO: " + d.message), d.dismiss()))
    pg.erros = erros
    return pg

def agendar(pg, nome="Teste Silva", tel="37988776655", servico="Corte", hora_idx=0):
    pg.goto(B + "cliente.html"); pg.wait_for_timeout(900)
    pg.click(f'.servico:has-text("{servico}") >> nth=0'); pg.wait_for_timeout(500)
    # Horários ficam em abas (Manhã/Tarde): procura um dia e uma aba com horários suficientes
    def basta():
        if pg.locator("button.horario").count() > hora_idx: return True
        for a in range(pg.locator(".aba").count()):
            pg.locator(".aba").nth(a).click(); pg.wait_for_timeout(150)
            if pg.locator("button.horario").count() > hora_idx: return True
        return False
    dias = pg.locator('.dia:not([disabled])')
    for i in range(dias.count()):
        if basta(): break
        dias.nth(i).click(); pg.wait_for_timeout(450)
    pg.locator("button.horario").nth(hora_idx).click()
    pg.fill("#nome", ""); pg.fill("#tel", "")
    pg.type("#nome", nome); pg.type("#tel", tel)

with sync_playwright() as p:
    b = p.chromium.launch()

    print("===== LARGURAS DE TELA (sem rolagem lateral) =====")
    for w, h in [(320, 568), (360, 740), (390, 844), (430, 932), (768, 1024), (844, 390), (1366, 768)]:
        c = ctx_de(b, w, h, celular=w < 1000); pg = pagina(c)
        largos = []
        for pag in ["cliente.html", "barbeiro.html", "gestao.html", "ajustes.html", "privacidade.html"]:
            pg.goto(B + pag); pg.wait_for_timeout(900)
            if pag == "cliente.html":
                pg.click('.servico >> nth=2'); pg.wait_for_timeout(500)
            sw = pg.evaluate("document.documentElement.scrollWidth")
            if sw > w: largos.append(f"{pag}={sw}")
            if w == 320: pg.screenshot(path=PASTA + f"320-{pag}.jpg", type="jpeg", quality=80, full_page=False)
        ok(f"{w}x{h}", not largos and not pg.erros, ", ".join(largos + pg.erros))
        c.close()

    print("===== XSS: nome malicioso digitado pelo cliente =====")
    c = ctx_de(b); pg = pagina(c)
    pg.add_init_script("window.__xss = 0;")
    agendar(pg, nome='<img src=x onerror="window.__xss=1">Zé', tel="37988770001")
    pg.click("#agendar"); pg.wait_for_timeout(900)
    agendar(pg, nome='"><script>window.__xss=2</script>', tel="37988770002", hora_idx=1)
    pg.click("#agendar"); pg.wait_for_timeout(900)
    agendar(pg, nome='=HYPERLINK("http://golpe.com","clique")', tel="37988770003", hora_idx=2)
    pg.click("#agendar"); pg.wait_for_timeout(900)
    for pag in ["barbeiro.html", "gestao.html"]:
        pg.goto(B + pag); pg.wait_for_timeout(1200)
        if pag == "gestao.html":
            pg.click('[role=tab]:has-text("Buscar")'); pg.wait_for_timeout(300); pg.fill("#busca", "Zé"); pg.wait_for_timeout(700)
            if pg.locator(".cliente-linha").count(): pg.locator(".cliente-linha").first.click(); pg.wait_for_timeout(700)
        ok(f"código não executa em {pag}", pg.evaluate("window.__xss || 0") == 0 and pg.locator("main img[src='x']").count() == 0,
           f"__xss={pg.evaluate('window.__xss || 0')}")
    # exportação: fórmula maliciosa na planilha
    pg.goto(B + "gestao.html"); pg.wait_for_timeout(1200)
    pg.click('.chip:has-text("Outro")'); pg.wait_for_timeout(200)
    with pg.expect_download() as dl:
        pg.click('button:has-text("Exportar")')
    conteudo = open(dl.value.path(), encoding="utf-8-sig").read()
    linha = next((l for l in conteudo.splitlines() if "HYPERLINK" in l), "")
    ok("planilha não executa fórmula vinda do nome", '"=HYPERLINK' not in linha, linha[:90])
    c.close()

    print("===== CLIENTE: entradas e cliques =====")
    c = ctx_de(b); pg = pagina(c)
    pg.goto(B + "cliente.html"); pg.wait_for_timeout(900)
    ok("Agendar começa desativado", pg.is_disabled("#agendar"))
    agendar(pg, nome="A", tel="37988770010")
    ok("nome com 1 letra não deixa agendar", pg.is_disabled("#agendar"))
    pg.fill("#nome", "Ana"); pg.fill("#tel", ""); pg.type("#tel", "991626434")
    ok("telefone sem DDD não deixa agendar", pg.is_disabled("#agendar"))
    pg.fill("#tel", ""); pg.type("#tel", "037991626434")
    ok("telefone com 0 na frente é aceito", not pg.is_disabled("#agendar"), pg.input_value("#tel"))
    pg.fill("#tel", ""); pg.type("#tel", "37988770011")
    antes = pg.evaluate("JSON.parse(localStorage.getItem('demo-barbearia-v9')).agendamentos.length")
    pg.locator("#agendar").dblclick(); pg.wait_for_timeout(1200)
    depois = pg.evaluate("JSON.parse(localStorage.getItem('demo-barbearia-v9')).agendamentos.length")
    ok("duplo toque em Agendar cria só 1", depois - antes == 1, f"criou {depois - antes}")
    # celular compartilhado: dados do cliente anterior aparecem?
    pg.goto(B + "cliente.html"); pg.wait_for_timeout(900)
    pg.click('.servico >> nth=0'); pg.wait_for_timeout(300)
    tem = pg.locator("text=Não é você").count() > 0
    ok("celular compartilhado: há opção 'Não é você? Limpar dados'", tem)
    if tem:
        pg.click("text=Não é você"); pg.wait_for_timeout(200)
        ok("limpar apaga nome e telefone da tela e do celular", pg.input_value("#nome") == "" and pg.evaluate("localStorage.getItem('cliente')") is None)
    # rolagem guiada
    pg.goto(B + "cliente.html"); pg.wait_for_timeout(900)
    y0 = pg.evaluate("scrollY"); pg.click('.servico >> nth=1'); pg.wait_for_timeout(700)
    ok("depois do serviço, a tela leva até os dias", pg.evaluate("scrollY") > y0 + 100, f"rolou {pg.evaluate('scrollY') - y0}px")
    # meu-horario
    pg.goto(B + "meu-horario.html?t=lixo"); pg.wait_for_timeout(700)
    ok("link inválido mostra aviso", "Link inválido" in pg.inner_text("main"))
    pg.goto(B + "meu-horario.html?t=00000000-0000-4000-8000-000000000000"); pg.wait_for_timeout(700)
    ok("link de agendamento inexistente mostra aviso", "Não encontramos" in pg.inner_text("main"))
    ok("sem erros de script no cliente", not pg.erros, "; ".join(pg.erros))
    c.close()

    print("===== BARBEIRO: fechamento =====")
    c = ctx_de(b); pg = pagina(c)
    pg.goto(B + "barbeiro.html"); pg.wait_for_timeout(1300)
    # em dia fechado (domingo/segunda) a agenda de hoje está vazia: vai para o próximo dia com horários
    for _ in range(4):
        if pg.locator(".concluir").count(): break
        pg.evaluate("""() => { const i = document.getElementById('data-avulsa'); const d = new Date((i.value || new Date().toISOString().slice(0,10)) + 'T12:00'); d.setDate(d.getDate() + 1);
          i.value = d.toISOString().slice(0,10); i.dispatchEvent(new Event('change', { bubbles: true })); i.dispatchEvent(new Event('input', { bubbles: true })); }""")
        pg.wait_for_timeout(800)
    pg.locator(".concluir").first.click(); pg.wait_for_timeout(300)
    campo = pg.locator(".fechamento input").first
    for txt, esperado in [("55.50", "R$ 55,50"), ("55,50", "R$ 55,50"), ("1.200", "R$ 1.200,00"), ("-5", "Digite"), ("abc", "Digite")]:
        campo.fill(txt); pg.wait_for_timeout(150)
        mostrado = pg.locator(".fechamento .btn").first.inner_text() + " | " + pg.locator(".calc").first.inner_text()
        ok(f"valor digitado '{txt}'", esperado.replace(" ", " ") in mostrado.replace(" ", " "), mostrado)
    campo.fill("600"); pg.wait_for_timeout(150)
    ok("valor 10x maior que a tabela gera alerta", "acima" in pg.locator(".calc").first.inner_text().lower(), pg.locator(".calc").first.inner_text())
    pg.locator('.fechamento .btn:has-text("Voltar")').click(); pg.wait_for_timeout(200)
    ok("sem erros de script no barbeiro", not pg.erros, "; ".join(pg.erros))
    print("===== GESTÃO =====")
    pg.goto(B + "gestao.html"); pg.wait_for_timeout(1300)
    pg.click('.chip:has-text("Outro")'); pg.wait_for_timeout(300)
    pg.fill("#p-ini", "2026-11-10"); pg.fill("#p-fim", "2026-11-01"); pg.dispatch_event("#p-fim", "change"); pg.wait_for_timeout(700)
    ok("período invertido mostra mensagem clara", "Escolha um período" in pg.inner_text("main"), pg.inner_text("main")[:80])
    ok("sem erros de script na gestão", not pg.erros, "; ".join(pg.erros))
    c.close()

    print("===== AJUSTES =====")
    c = ctx_de(b); pg = pagina(c)
    pg.goto(B + "ajustes.html"); pg.wait_for_timeout(1200)
    pg.click('summary:has-text("Serviços")'); pg.wait_for_timeout(200)
    pg.fill("#s-preco-1", "65"); pg.locator('form.servico-edicao:has(#s-preco-1) button[type=submit]').click(); pg.wait_for_timeout(900)
    pg.goto(B + "cliente.html"); pg.wait_for_timeout(900)
    ok("novo preço do corte aparece para o cliente", "65,00" in pg.locator('.servico >> nth=0').inner_text(), pg.locator('.servico >> nth=0').inner_text().replace("\n", " "))
    pg.goto(B + "ajustes.html"); pg.wait_for_timeout(1200)
    pg.fill("#f-fecha", "08:00"); pg.click('button:has-text("Salvar funcionamento")'); pg.wait_for_timeout(400)
    ok("fechar antes de abrir é recusado", "depois do de abrir" in pg.inner_text("main"))
    pg.fill("#f-fecha", "19:00"); pg.click('#f-tem-almoco'); pg.click('button:has-text("Salvar funcionamento")'); pg.wait_for_timeout(900)
    pg.goto(B + "cliente.html"); pg.wait_for_timeout(900); pg.click('.servico >> nth=1'); pg.wait_for_timeout(700)
    pg.click('.dia:not([disabled]) >> nth=3'); pg.wait_for_timeout(700)
    hs = pg.locator("button.horario").all_inner_texts()
    for a in range(pg.locator(".aba").count()):  # junta os horários de todas as abas
        pg.locator(".aba").nth(a).click(); pg.wait_for_timeout(150)
        hs += [h for h in pg.locator("button.horario").all_inner_texts() if h not in hs]
    ok("sem almoço, horários de 12h aparecem", any(h.startswith("12:") for h in hs) or not hs, ",".join(hs[:12]))
    pg.goto(B + "ajustes.html"); pg.wait_for_timeout(1200)
    ok("sem erros de script nos ajustes", not pg.erros, "; ".join(pg.erros))
    pg.screenshot(path=PASTA + "ajustes.jpg", type="jpeg", quality=80, full_page=True)
    c.close()

    print("===== ACESSIBILIDADE =====")
    c = ctx_de(b); pg = pagina(c)
    falhas = []
    for pag in ["cliente.html", "barbeiro.html", "gestao.html", "ajustes.html"]:
        pg.goto(B + pag); pg.wait_for_timeout(1100)
        if pag == "cliente.html": pg.click('.servico >> nth=0'); pg.wait_for_timeout(400)
        if pag == "barbeiro.html":
            pg.click('summary:has-text("Novo atendimento")'); pg.click('summary:has-text("Bloquear")'); pg.wait_for_timeout(200)
        sem = pg.evaluate("""() => [...document.querySelectorAll('input,select,button,a[href]')].filter(e => {
            if (e.closest('[hidden]') || e.classList.contains('armadilha')) return false;
            const nome = (e.getAttribute('aria-label') || e.textContent || '').trim() || (e.id && document.querySelector('label[for="'+e.id+'"]')) || e.closest('label') || e.getAttribute('placeholder') && e.tagName==='INPUT' && false;
            return !nome; }).map(e => e.outerHTML.slice(0, 80))""")
        if sem: falhas.append(f"{pag}: {sem[:3]}")
        pequenos = pg.evaluate("""() => [...document.querySelectorAll('button,a[href],input,select,summary')].filter(e => !e.closest('p')).filter(e => {
            const r = e.getBoundingClientRect(); return r.width && r.height && !e.closest('[hidden]') && !e.classList.contains('armadilha') && (r.height < 40) && e.type !== 'checkbox'; })
            .map(e => (e.textContent || e.id || e.tagName).trim().slice(0, 20) + ':' + Math.round(e.getBoundingClientRect().height))""")
        if pequenos: falhas.append(f"{pag} toques pequenos: {pequenos[:6]}")
    ok("todo controle tem nome/rótulo e altura de toque ≥ 40px", not falhas, " | ".join(falhas))
    c.close()

    print("===== MODO ESCURO =====")
    c = ctx_de(b, escuro=True); pg = pagina(c)
    for pag in ["cliente.html", "barbeiro.html", "gestao.html"]:
        pg.goto(B + pag); pg.wait_for_timeout(1100)
        if pag == "cliente.html": pg.click('.servico >> nth=2'); pg.wait_for_timeout(500); pg.locator("button.horario").first.click()
        pg.screenshot(path=PASTA + f"escuro-{pag}.jpg", type="jpeg", quality=80)
    c.close()
    b.close()
srv.shutdown()
print(f"\nRESUMO: {sum(1 for r in res if r[0])} passaram, {sum(1 for r in res if not r[0])} falharam")
