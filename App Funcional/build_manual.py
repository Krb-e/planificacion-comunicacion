# -*- coding: utf-8 -*-
"""Genera el Manual de Uso (PDF) del Sistema de Planificaciones · Krab-e · v3.1 (v7)."""
import os
from reportlab.lib.pagesizes import A4
from reportlab.lib.units import mm
from reportlab.lib.colors import HexColor
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.platypus import (BaseDocTemplate, PageTemplate, Frame, Paragraph, Spacer,
                                Table, TableStyle, NextPageTemplate, PageBreak, Image, CondPageBreak, KeepTogether)
from reportlab.lib.styles import ParagraphStyle
from reportlab.lib.enums import TA_LEFT, TA_RIGHT

ASSET = "/tmp/man"
OUT   = "/tmp/man/Manual de Uso - Sistema de Planificaciones.pdf"

pdfmetrics.registerFont(TTFont("Bitroad", f"{ASSET}/Bitroad.ttf"))
BODY, BODYB, BODYI = "Helvetica", "Helvetica-Bold", "Helvetica-Oblique"
TITLE = "Bitroad"

BG     = HexColor("#191919")
CARD   = HexColor("#1f1f1f")
HEADER = HexColor("#2a2a2a")
TEXT   = HexColor("#e6e6e6")
MUTED  = HexColor("#8a8a8a")
BORDER = HexColor("#333333")
ORANGE = HexColor("#ff700a")
GREEN  = HexColor("#4dcc80")
WARN   = HexColor("#ffd88a")

PW, PH = A4
ML = MR = 18*mm

# ---------- paragraph styles ----------
def P(size, font=BODY, color=TEXT, leading=None, space=4, align=TA_LEFT, tracking=0):
    return ParagraphStyle(f"s{size}{font}{color}", fontName=font, fontSize=size,
                          textColor=color, leading=leading or size*1.45,
                          spaceAfter=space, alignment=align, tracking=tracking)

st_body   = P(10.5, leading=16, space=7)
st_lead   = P(11, color=HexColor("#c8c8c8"), leading=16.5, space=8)
st_eyebrow= P(9, font=BODYB, color=ORANGE, space=6, tracking=1.6)
st_secnum = ParagraphStyle("secnum", fontName=TITLE, fontSize=34, textColor=ORANGE, leading=34, spaceAfter=2)
st_sectit = ParagraphStyle("sectit", fontName=TITLE, fontSize=17, textColor=TEXT, leading=20, spaceAfter=12)
st_sub    = P(9.5, font=BODYB, color=ORANGE, space=4, tracking=1.2)
st_cell   = P(9.5, leading=13.5, space=0)
st_cellb  = P(9.5, font=BODYB, color=TEXT, leading=13.5, space=0)
st_cellm  = P(9.5, color=MUTED, leading=13.5, space=0)
st_th     = P(8, font=BODYB, color=MUTED, space=0, tracking=1.2)
st_thacc  = P(8, font=BODYB, color=ORANGE, space=0, tracking=1.2)

def para(t, s=st_body): return Paragraph(t, s)

# ---------- section header flowable ----------
def section(num, title):
    t = Table([[Paragraph(num, st_secnum)],
               [Paragraph(title, st_sectit)]], colWidths=[PW-ML-MR])
    t.setStyle(TableStyle([("LEFTPADDING",(0,0),(-1,-1),0),("RIGHTPADDING",(0,0),(-1,-1),0),
                           ("TOPPADDING",(0,0),(-1,-1),0),("BOTTOMPADDING",(0,0),(0,0),0),
                           ("BOTTOMPADDING",(0,1),(0,1),6),
                           ("LINEBELOW",(0,1),(0,1),1.2,ORANGE)]))
    return t

def bullets(items, s=st_body, gap=5):
    rows=[]
    for it in items:
        rows.append([Paragraph("•", P(10.5,color=ORANGE)), Paragraph(it, s)])
    t=Table(rows, colWidths=[6*mm, PW-ML-MR-6*mm])
    t.setStyle(TableStyle([("LEFTPADDING",(0,0),(-1,-1),0),("RIGHTPADDING",(0,0),(-1,-1),2),
                           ("TOPPADDING",(0,0),(-1,-1),gap),("BOTTOMPADDING",(0,0),(-1,-1),gap),
                           ("VALIGN",(0,0),(-1,-1),"TOP")]))
    return t

def datatable(header, rows, widths, accent_last=False):
    data=[[Paragraph(h, st_thacc if (accent_last and i==len(header)-1) else st_th) for i,h in enumerate(header)]]
    for r in rows:
        data.append([Paragraph(c[0] if isinstance(c,tuple) else c,
                     c[1] if isinstance(c,tuple) else st_cell) for c in r])
    t=Table(data, colWidths=widths, repeatRows=1)
    ts=[("BACKGROUND",(0,0),(-1,0),HEADER),
        ("LINEBELOW",(0,0),(-1,0),0.8,BORDER),
        ("LEFTPADDING",(0,0),(-1,-1),9),("RIGHTPADDING",(0,0),(-1,-1),9),
        ("TOPPADDING",(0,0),(-1,-1),7),("BOTTOMPADDING",(0,0),(-1,-1),7),
        ("VALIGN",(0,0),(-1,-1),"TOP"),
        ("ROWBACKGROUNDS",(0,1),(-1,-1),[CARD, HexColor("#232323")]),
        ("LINEBELOW",(0,1),(-1,-2),0.4,HexColor("#262626"))]
    t.setStyle(TableStyle(ts))
    return t

def alert(text, color=ORANGE, s=None):
    p=Paragraph(text, s or P(10, color=HexColor("#d0d0d0"), leading=15))
    t=Table([[p]], colWidths=[PW-ML-MR])
    t.setStyle(TableStyle([("BACKGROUND",(0,0),(-1,-1),CARD),
                           ("LINEBEFORE",(0,0),(0,-1),3,color),
                           ("LEFTPADDING",(0,0),(-1,-1),14),("RIGHTPADDING",(0,0),(-1,-1),14),
                           ("TOPPADDING",(0,0),(-1,-1),11),("BOTTOMPADDING",(0,0),(-1,-1),11)]))
    return t

# ---------- page background + footer ----------
def bg_footer(canvas, doc):
    canvas.saveState()
    canvas.setFillColor(BG); canvas.rect(0,0,PW,PH,fill=1,stroke=0)
    canvas.setFillColor(MUTED); canvas.setFont(BODY, 7)
    canvas.drawString(ML, 10*mm, "MANUAL DE USO · SISTEMA DE PLANIFICACIONES MENSUALES · KRAB-E")
    canvas.setFont(TITLE, 8); canvas.setFillColor(ORANGE)
    canvas.drawRightString(PW-MR, 10*mm, f"PAG. {doc.page}")
    canvas.setStrokeColor(BORDER); canvas.setLineWidth(0.5)
    canvas.line(ML, 13*mm, PW-MR, 13*mm)
    canvas.restoreState()

def cover_bg(canvas, doc):
    canvas.saveState()
    canvas.setFillColor(BG); canvas.rect(0,0,PW,PH,fill=1,stroke=0)
    # orange accent bar
    canvas.setFillColor(ORANGE); canvas.rect(ML, PH-70*mm, 26*mm, 3, fill=1, stroke=0)
    canvas.restoreState()

# ---------- build ----------
frame = Frame(ML, 16*mm, PW-ML-MR, PH-16*mm-14*mm, id="body",
              leftPadding=0,rightPadding=0,topPadding=0,bottomPadding=0)
cover_frame = Frame(ML, 30*mm, PW-ML-MR, PH-30*mm-40*mm, id="cover",
                    leftPadding=0,rightPadding=0,topPadding=0,bottomPadding=0)

doc = BaseDocTemplate(OUT, pagesize=A4, leftMargin=ML, rightMargin=MR,
                      topMargin=16*mm, bottomMargin=16*mm, title="Manual de Uso · Sistema de Planificaciones",
                      author="Krab-e")
doc.addPageTemplates([
    PageTemplate(id="cover", frames=[cover_frame], onPage=cover_bg),
    PageTemplate(id="body",  frames=[frame], onPage=bg_footer),
])

S=[]
# ===== COVER =====
S.append(Spacer(1, 40*mm))
S.append(Paragraph("DOCUMENTO INTERNO · KRAB-E", st_eyebrow))
S.append(Paragraph("MANUAL DE USO", ParagraphStyle("cv",fontName=TITLE,fontSize=40,textColor=TEXT,leading=42,spaceAfter=2)))
S.append(Paragraph('SISTEMA DE <font color="#ff700a">PLANIFICACIONES</font>', ParagraphStyle("cv2",fontName=TITLE,fontSize=34,textColor=TEXT,leading=38,spaceAfter=2)))
S.append(Paragraph("MENSUALES", ParagraphStyle("cv3",fontName=TITLE,fontSize=34,textColor=TEXT,leading=38,spaceAfter=18)))
S.append(Paragraph("Guía completa para el equipo Krab-e: acceso con Google, roles, flujo de trabajo, "
                   "notificaciones por responsable (app + Slack), QA por pieza, estado masivo del mes, uso diario, mantenimiento y "
                   "resolución de problemas.", P(11,color=HexColor("#c0c0c0"),leading=17)))
S.append(Spacer(1, 10*mm))
S.append(Paragraph("Versión 3.2 · Julio 2026 · Documento interno Krab-e", P(9.5,font=BODYB,color=ORANGE,tracking=0.6)))
S.append(NextPageTemplate("body")); S.append(PageBreak())

# ===== TOC =====
S.append(section("", "CONTENIDO"))
S.append(Spacer(1,6))
toc=[("01","Qué es el sistema"),("02","Accesos"),("03","Roles y permisos"),
     ("04","Flujo de trabajo: estados"),("05","Notificaciones"),("06","Uso diario · Equipo"),
     ("07","Guía para el cliente"),("08","Buenas prácticas"),("09","Mantenimiento"),
     ("10","Problemas comunes"),("11","Ficha técnica")]
rows=[[Paragraph(n,P(12,font=TITLE,color=ORANGE)), Paragraph(t,P(12,color=TEXT))] for n,t in toc]
tt=Table(rows,colWidths=[16*mm, PW-ML-MR-16*mm])
tt.setStyle(TableStyle([("LEFTPADDING",(0,0),(-1,-1),0),("TOPPADDING",(0,0),(-1,-1),7),
                        ("BOTTOMPADDING",(0,0),(-1,-1),7),("VALIGN",(0,0),(-1,-1),"MIDDLE"),
                        ("LINEBELOW",(0,0),(-1,-2),0.4,HexColor("#262626"))]))
S.append(tt)
S.append(PageBreak())

# ===== 01 =====
S.append(section("01","QUÉ ES EL SISTEMA"))
S.append(para("Plataforma interna de Krab-e para planificar el contenido mensual de cada cliente en un solo "
              "lugar. El CM arma el calendario y las bajadas, el DG sube las piezas, y el cliente revisa, "
              "comenta y aprueba, todos sobre los mismos datos, cada uno con su nivel de acceso.", st_lead))
S.append(Spacer(1,4))
S.append(datatable(["Vista","Qué hay ahí"],[
    [("Clientes",st_cellb),"Tablero del equipo: tarjetas por cliente (con CM, DG, PM, posteos/mes), alta/edición/eliminación de clientes, gestión del equipo, notificaciones Slack, resumen del mes."],
    [("Plan mensual",st_cellb),"Brief + comentarios del equipo + calendario + panel Publicaciones/Status del mes a la derecha. Selector de mes/año. Dentro de cada cliente."],
    [("Publicación",st_cellb),"Vista de trabajo: bajada del CM y piezas del DG a la izquierda; feedback e historial a la derecha."],
    [("Feed preview",st_cellb),"Grilla de Instagram con la pieza 1 de cada publicación de feed (sin stories ni descartados)."],
    [("Pendientes",st_cellb),("Bandeja personal (ícono campana con contador): lo que espera tu acción en todos los clientes, feedback nuevo y menciones.",st_cellm)],
], [34*mm, PW-ML-MR-34*mm]))
S.append(Spacer(1,7*mm)); S.append(CondPageBreak(58*mm))

# ===== 02 =====
S.append(section("02","ACCESOS"))
S.append(Paragraph("URL DE LA APP", st_sub))
S.append(para('<font color="#ff700a">https://planificaciones-krabe.netlify.app</font>', P(11,font=BODYB)))
S.append(Spacer(1,6))
S.append(Paragraph("EQUIPO · LOGIN CON GOOGLE", st_sub))
S.append(para("Cada miembro entra con “Entrar con Google · Equipo” usando su cuenta @krab-e.com. Doble candado: "
              "Google solo acepta cuentas de la organización, y además el email debe estar dado de alta en la app. "
              "Alta/baja desde Clientes → Gestión de accesos → Gestionar equipo (no hay auto-registro)."))
S.append(Paragraph("CLIENTES · LINK DIRECTO", st_sub))
S.append(para("Cada cliente entra con su link propio (token incluido): abre directo en su espacio, no ve otros "
              "clientes ni el tablero. Link en su tarjeta → “Compartir con cliente”, con toggles y regeneración."))
S.append(alert("El token de respaldo del equipo está <b>desactivado</b> por seguridad (Google es la única puerta). "
               "Reactivación de emergencia documentada en ACCESOS.md."))
S.append(Spacer(1,7*mm)); S.append(CondPageBreak(58*mm))

# ===== 03 =====
S.append(section("03","ROLES Y PERMISOS"))
S.append(datatable(["Acción","CM","DG","Cliente"],[
    ["Crear/editar/eliminar clientes y meses",("Sí",st_cellb),("Sí",st_cellb),", "],
    ["Armar calendario y publicaciones",("Sí",st_cellb),("Sí",st_cellb),"Ver"],
    ["Bajada, copys, referencias",("Sí",st_cellb),"Ver / comentar","Ver"],
    ["Subir previews (imagen o link Drive)","Puede",("Sí",st_cellb),", "],
    ["Comentar / feedback por pieza",("Sí",st_cellb),("Sí",st_cellb),"Sí (si habilitado)"],
    ["Comentarios del equipo en el plan",("Sí",st_cellb),("Sí",st_cellb),"No los ve"],
    ["Aprobar o pedir modificación",", ",", ",("Sí",st_cellb)],
    ["Cambiar estados del flujo",("Sí",st_cellb),("Sí",st_cellb),"Solo aprobar / modif."],
    ["Estado de toda la planificación → Slack",("Sí",st_cellb),("Sí",st_cellb),", "],
    ["Gestionar equipo, Slack y accesos",("Sí",st_cellb),("Sí",st_cellb),", "],
], [PW-ML-MR-3*22*mm, 22*mm, 22*mm, 22*mm], accent_last=False))
S.append(Spacer(1,7*mm)); S.append(CondPageBreak(58*mm))

# ===== 04 =====
S.append(section("04","FLUJO DE TRABAJO: ESTADOS"))
S.append(para("9 estados. El equipo los cambia desde el stepper; el cliente solo dispara “Aprobar” o “Pedir "
              "modificación”. Semáforo: amarillo previo al feedback, naranja con modificaciones, verde resuelto, "
              "gris descartado.", st_lead))
S.append(Spacer(1,4))
S.append(datatable(["Estado","Quién","Significa / dispara"],[
    [("Listo para diseñar",st_cellb),"Equipo","El CM cargó la bajada; queda para el DG."],
    [("En diseño",st_cellb),"Equipo","El DG está diseñando las piezas."],
    [("Diseñado · esperando aprob.",st_cellb),"Equipo","Piezas listas; queda para el CM y el cliente."],
    [("Modificando",st_cellb),"Cliente / equipo","Hay feedback por aplicar (lo dispara “Pedir modificación”)."],
    [("Modificado · esperando aprob.",st_cellb),"Equipo","Cambios aplicados; vuelve al cliente para re-revisión."],
    [("Aprobado",st_cellb),"Cliente","OK final del cliente."],
    [("Programado",st_cellb),"Equipo","Cargado en el programador (Meta, etc.)."],
    [("Publicado",st_cellb),"Equipo","Ya salió en la red."],
    [("Descartado",st_cellb),"Equipo","No se publica. Sale del feed preview, queda de registro."],
], [46*mm, 30*mm, PW-ML-MR-76*mm]))
S.append(Spacer(1,8))
S.append(alert("Cambiar un estado <b>uno por uno es interno</b>: actualiza el historial y tu bandeja de Pendientes, "
               "pero <b>ya no dispara Slack</b> (antes hacía demasiado ruido). Para avisar al equipo por Slack usá "
               "“<b>Estado de toda la planificación</b>” en el calendario (ver sección 05).", color=GREEN,
               s=P(10,color=HexColor("#d0d0d0"),leading=15)))
S.append(Spacer(1,7*mm)); S.append(CondPageBreak(58*mm))

# ===== 05 =====
S.append(section("05","NOTIFICACIONES"))
S.append(para("El sistema avisa en dos planos: <b>dentro de la app</b> (todo) y <b>en Slack</b> (solo lo importante, "
              "sin spam).", st_lead))
S.append(Paragraph("DENTRO DE LA APP", st_sub))
S.append(bullets([
    "<b>Ícono campana</b>: siempre visible en la barra, con contador naranja. Lleva a “Pendientes”, tu bandeja personal que cruza todos los clientes.",
    "<b>Pendientes</b>: cada persona ve solo los clientes donde es responsable (CM, DG o PM), no los del resto del equipo. Lista lo que espera tu acción (Listo para diseñar, Diseñado para revisar, Aplicar feedback, Feedback nuevo del cliente, Te mencionaron). Abrir la publicación la marca como leída y la saca del contador; vuelve a aparecer solo si hay novedad nueva.",
    "<b>Todos</b> los cambios de estado por publicación se ven acá al instante (historial + Pendientes). Esto es interno y no molesta a nadie en Slack.",
]))
S.append(Paragraph("EN SLACK (CANAL #status_planificaciones)", st_sub))
S.append(para("Slack recibe <b>solo dos cosas</b>, para que el canal no se llene de avisos:"))
S.append(bullets([
    "<b>Estado de toda la planificación</b>: un único mensaje resumen cuando aplicás un estado a toda la planificación (ver abajo).",
    "<b>@menciones</b>: cuando arrobás a alguien en un comentario, le llega a Slack.",
]))
S.append(alert("Los cambios de estado <b>uno por uno ya no van a Slack</b>, quedan internos en la app. Así el canal "
               "solo muestra hitos del mes y menciones directas.", color=GREEN,
               s=P(10,color=HexColor("#d0d0d0"),leading=15)))
S.append(Spacer(1,7*mm)); S.append(CondPageBreak(58*mm))

# ===== 05b (continua) =====
S.append(Spacer(1,4*mm))
S.append(Paragraph("ESTADO DE TODA LA PLANIFICACIÓN (AVISO ÚNICO)", st_sub))
S.append(para("En la vista de <b>calendario</b> (dentro de un cliente), al lado de “+ Agregar contenido”, el equipo "
              "tiene el botón <b>“Estado de toda la planificación”</b>. Elegís un estado y con un clic lo aplica a "
              "<b>todas</b> las publicaciones del mes de una sola vez, y manda <b>un solo mensaje</b> a "
              "#status_planificaciones (estado + cliente + mes + cantidad de publicaciones + link)."))
S.append(para("Sirve para “mandar a diseñar toda la plani”, “todo aprobado”, “todo programado”, etc. sin tener que "
              "tocar publicación por publicación ni spamear el canal."))
S.append(Paragraph("MENCIONES (@) Y ARROBADO EN SLACK", st_sub))
S.append(para("Escribí @primernombre en cualquier comentario, al tipear “@” aparece un desplegable con los nombres "
              "del equipo. La persona lo ve en sus Pendientes y (si Slack está activo) en el canal."))
S.append(para("Para que Slack arrobe de verdad (notificación roja), cada miembro necesita su <b>ID de Slack</b> "
              "cargado en Gestionar equipo. Se obtiene en Slack → perfil de la persona → ... (Más) → “Copiar ID de "
              "miembro” (tipo U01ABC...). Sin ID, el aviso sale con el nombre en negrita (sin notificar). Se pega en "
              "Clientes → Gestionar equipo → “+ ID / editar”."))
S.append(Paragraph("ENCENDER / APAGAR SLACK", st_sub))
S.append(para("Clientes → Gestión de accesos → “Notificaciones Slack”. Se pega el Incoming Webhook del canal; se "
              "borra para apagar. Ya está configurado apuntando a #status_planificaciones."))
S.append(Spacer(1,7*mm)); S.append(CondPageBreak(58*mm))

# ===== 06 =====
S.append(section("06","USO DIARIO · EQUIPO"))
S.append(Paragraph("ENTRAR Y MOVERSE", st_sub))
S.append(para("“Entrar con Google · Equipo” con tu cuenta @krab-e.com (de corrido). Tu nombre firma tus comentarios. "
              "“Actualizar datos” trae los últimos cambios de tus compañeros; “‹ Atrás” vuelve a la pantalla "
              "anterior. Plan mensual y Feed preview aparecen dentro de un cliente (el chip naranja indica cuál); "
              "la campana/Pendientes es global."))
S.append(Paragraph("CREAR Y EDITAR CLIENTES", st_sub))
S.append(bullets([
    "“+ Nuevo cliente”: nombre, rubro, CM, DG, PM, canales, posteos/mes, historias/mes, primer mes y Drive.",
    "“Editar datos” en la tarjeta para cambiarlos. Desde ahí también se elimina el cliente (pide escribir el nombre; borra todo su historial).",
]))
S.append(Paragraph("ARMAR EL MES", st_sub))
S.append(bullets([
    "Selector de año + meses; los apagados se crean con un click. “Eliminar este mes” borra esa planificación.",
    "Brief: sugerencias, productos y estrategia (la estrategia vive acá, no en cada posteo). Debajo, comentarios del equipo (internos, con @menciones).",
    "“+ Agregar contenido” (o el + sobre un día): fecha, tipo (reel / carrusel / posteo-flyer / stories / otro), título y objetivo (desplegable). Arranca en “Listo para diseñar”.",
    "<b>“Estado de toda la planificación”</b>: pone todas las publicaciones del mes en un estado de una vez y avisa al canal con un único mensaje (ideal para mandar a diseñar o aprobar la plani entera).",
    "Reorganizar es arrastrar: soltá un contenido en otro día y su fecha se actualiza sola.",
]))
S.append(Spacer(1,7*mm)); S.append(CondPageBreak(58*mm))

# ===== 06b =====
S.append(Spacer(1,4*mm))
S.append(Paragraph("TRABAJAR UNA PUBLICACIÓN", st_sub))
S.append(bullets([
    "Izquierda: bajada creativa (CM) y piezas (DG, con subir imagen / link Drive / texto). Máx. 6 piezas; posteo-flyer = 1; stories no lleva copy.",
    "Derecha: feedback (columna fija, con comentar y @menciones, el campo crece al escribir) e historial de estados.",
    "Flechas ‹ Anterior / Siguiente › arriba de cada publicación para moverte por las fechas del mes sin volver al calendario.",
    "Previews con el tamaño real por tipo (stories y reels 9:16, feed y carrusel 1080x1440 vertical). Se clickean para ampliar y el DG puede arrastrar el archivo desde su carpeta directo sobre la pieza.",
    "QA por pieza: en cada pieza el equipo tiene ‘Aprobada’ y ‘Pedir cambio’ para marcar, una por una, cuáles quedan listas y cuáles hay que rehacer (borde verde o naranja).",
    "Los links pegados en cualquier campo se vuelven clickeables. Todo autoguarda y se resalta en naranja al escribir.",
    "Estados: cambiá el estado según avanza (Enviar a aprobación, Programado, Publicado, etc.). El cambio es interno; para avisar por Slack usá “Estado de toda la planificación”.",
]))
S.append(Paragraph("COMPARTIR CON EL CLIENTE", st_sub))
S.append(para("Tarjeta → “Compartir con cliente” → Copiar link. Toggles: comentar/aprobar, ver flujo interno, acceso "
              "activo. “Regenerar” invalida el link anterior."))
S.append(Spacer(1,7*mm)); S.append(CondPageBreak(58*mm))

# ===== 07 =====
S.append(section("07","GUÍA PARA EL CLIENTE"))
S.append(para("Texto listo para reenviar:", st_lead))
S.append(Spacer(1,2))
box=[
 "¿Cómo revisás tu planificación?",
 "1. Entrá con el link que te compartimos (guardalo, es tu acceso personal).",
 "2. Vas a ver una lista simple con los contenidos “Para revisar y aprobar”. Esos son los que el equipo dejó listos.",
 "3. Entrá a cada una: vas a ver el copy y las piezas.",
 "4. Comentá abajo (podés anclar a una pieza puntual).",
 "5. “Aprobar” si está OK, o “Pedir modificación” + comentario.",
 "6. La pestaña Pendientes resume todo lo que espera tu revisión.",
 "La primera vez que comentes te pedirá tu nombre (para firmar).",
]
inner=[[Paragraph(box[0], P(11,font=BODYB,color=ORANGE))]]
for b in box[1:]:
    inner.append([Paragraph(b, P(10.5,color=HexColor("#d5d5d5"),leading=16))])
bt=Table(inner, colWidths=[PW-ML-MR-24])
bt.setStyle(TableStyle([("TOPPADDING",(0,0),(-1,-1),4),("BOTTOMPADDING",(0,0),(-1,-1),4),
                        ("LEFTPADDING",(0,0),(-1,-1),0),("RIGHTPADDING",(0,0),(-1,-1),0)]))
wrap=Table([[bt]], colWidths=[PW-ML-MR])
wrap.setStyle(TableStyle([("BACKGROUND",(0,0),(-1,-1),CARD),("BOX",(0,0),(-1,-1),1,BORDER),
                          ("LINEBEFORE",(0,0),(0,-1),3,ORANGE),
                          ("LEFTPADDING",(0,0),(-1,-1),16),("RIGHTPADDING",(0,0),(-1,-1),16),
                          ("TOPPADDING",(0,0),(-1,-1),14),("BOTTOMPADDING",(0,0),(-1,-1),14)]))
S.append(wrap)
S.append(Spacer(1,7*mm)); S.append(CondPageBreak(58*mm))

# ===== 08 =====
S.append(section("08","BUENAS PRÁCTICAS"))
S.append(bullets([
    "Un grupo de stories por día (máx. 6). Carruseles máx. 6 slides. Posteo-flyer: pieza única.",
    "Previews en JPG comprimido (ideal &lt;1 MB, límite 8 MB).",
    "Pedidos de modificación siempre con comentario.",
    "El estado es la fuente de verdad: mantenelo al día (alimenta Pendientes y el Status del mes).",
    "Para avisar al equipo por Slack, usá “Estado de toda la planificación” en vez de cambiar publicación por publicación.",
    "Coordinación interna del mes → comentarios del equipo del plan; feedback puntual → en la publicación.",
    "Cargá el ID de Slack de cada miembro para que las menciones arroben de verdad.",
    "“Actualizar datos” antes de trabajar sobre algo que otro pudo tocar.",
]))
S.append(Spacer(1,7*mm)); S.append(CondPageBreak(58*mm))

# ===== 09 =====
S.append(section("09","MANTENIMIENTO"))
S.append(datatable(["Componente","Servicio","Cuenta"],[
    [("App",st_cellb),"Netlify · “planificaciones-krabe”","app.netlify.com (Erick)"],
    [("Datos + Auth",st_cellb),"Supabase · “planificaciones-krabe”","supabase.com (Erick)"],
    [("Imágenes",st_cellb),"Supabase Storage · bucket “previews”","(mismo proyecto)"],
    [("Login Google",st_cellb),"Google Cloud · “planificaciones-krabe”","console.cloud.google.com"],
    [("Avisos Slack",st_cellb),"Slack app “Planificaciones”","api.slack.com/apps (Krab-e)"],
    [("Fuente",st_cellb),"Carpeta “Planificaciones Mensuales / App Funcional”","PC de Erick"],
], [30*mm, (PW-ML-MR-30*mm)*0.55, (PW-ML-MR-30*mm)*0.45]))
S.append(Spacer(1,8))
S.append(Paragraph("OPERACIONES FRECUENTES", st_sub))
S.append(bullets([
    "Alta/baja de miembros y sus IDs de Slack: todo desde la app (Gestionar equipo).",
    "Actualizar la app: Netlify → Deploys → arrastrar el zip nuevo (~30 seg).",
    "Pausa de Supabase: tras 7 días sin uso se pausa; dashboard → Resume (2 min).",
    "Cambiar canal de Slack: crear otro Incoming Webhook y pegarlo en Notificaciones Slack.",
]))
S.append(Spacer(1,7*mm)); S.append(CondPageBreak(58*mm))

# ===== 10 =====
S.append(section("10","PROBLEMAS COMUNES"))
S.append(datatable(["Síntoma","Causa / Solución"],[
    [("“OAuth state has expired” con Google",st_cellb),"Pasó mucho entre el botón y elegir cuenta → reintentar de corrido."],
    [("“Tu cuenta no está habilitada”",st_cellb),"El email no está de alta → agregarlo en Gestionar equipo."],
    [("Slack no arroba (sale el nombre en negrita)",st_cellb),"Falta el ID de Slack de esa persona → cargarlo en Gestionar equipo."],
    [("No llega nada a Slack",st_cellb),"Webhook vacío/desactivado → revisar Notificaciones Slack; o canal archivado."],
    [("Un cambio de estado no avisó a Slack",st_cellb),"Es lo esperado: los cambios individuales son internos. Usá “Estado de toda la planificación”."],
    [("La app da error al entrar",st_cellb),"Supabase pausado → Resume desde su dashboard."],
    [("No sube una imagen",st_cellb),">8 MB o no-imagen, o no estás logueado con Google."],
    [("No aparece lo que cargó un compañero",st_cellb),"Tocá “Actualizar datos”."],
], [70*mm, PW-ML-MR-70*mm]))
S.append(Spacer(1,7*mm)); S.append(CondPageBreak(58*mm))

# ===== 11 =====
S.append(section("11","FICHA TÉCNICA"))
S.append(datatable(["","Detalle"],[
    [("Arquitectura",st_cellb),"index.html estático + Supabase (PostgreSQL + Storage + Auth). Sin servidores propios."],
    [("Identidad",st_cellb),"Equipo: Google OAuth (PKCE) “Interno” restringido a krab-e.com + allowlist team_members. Clientes: tokens por link."],
    [("Notificaciones",st_cellb),"Pendientes por rol/persona (server-side). Slack vía pg_net → Incoming Webhook (tabla app_settings): SOLO aviso único por “Estado de toda la planificación” + @menciones. Los cambios de estado individuales son internos."],
    [("Reglas",st_cellb),"Tipos: reel, carrusel, posteo/flyer (única), stories (un grupo/día máx. 6), otro. Máx. 6 piezas. Objetivo por desplegable. Drag & drop de fechas."],
    [("Estados",st_cellb),"listo_disenar → en_diseno → esperando → modificando → modificado → aprobado → programado → publicado (+ descartado). Historial auditado. api_bulk_status aplica un estado a todo el mes."],
    [("Fuente",st_cellb),"App Funcional/: index.html, schema.sql, migracion-v2..v7.sql, GUIA-DEPLOY.md, ACCESOS.md, site.zip."],
    [("Costo",st_cellb),"USD 0 (Netlify + Supabase + Google Cloud + Slack, planes gratuitos)."],
    [("Historial",st_cellb),"v1 (7 jul) · v2 Google+Pendientes · v2.1 nav+drag&drop · v2.2 feedback CM · v2.3 flyer · v2.4 links · v2.5 notif+Slack · v3.0 Slack por rol · v3.1 anti-spam Slack + estado masivo · v3.2 QA por pieza, notificaciones por responsable, previews a tamaño real y vista de cliente simplificada (28 jul 2026)."],
], [30*mm, PW-ML-MR-30*mm]))
S.append(Spacer(1,10))
S.append(para("Manual de Uso v3.2 · Sistema de Planificaciones Mensuales · Krab-e · Julio 2026",
              P(9,color=MUTED,align=TA_LEFT,tracking=0.5)))

doc.build(S)
print("PDF OK ->", OUT, os.path.getsize(OUT), "bytes")
