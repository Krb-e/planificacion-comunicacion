# Crítica UI/UX — Sistema de Planificaciones Krab-e
Fecha: 5 nov 2026 · Build revisado: v58/v59 · Evaluado en vivo (vista equipo y vista cliente)

## Impresión general
El sistema tiene una identidad visual fuerte y coherente (dark + naranja Krab-e, tipografía display Bitroad) y una arquitectura de información clara. Se siente "producto", no prototipo. La mayor oportunidad no es estética sino de **legibilidad y densidad**: hay muchísimos microtextos en gris tenue, mayúsculas y 9–11px que cuestan leer, sobre todo para clientes que no están entrenados en la herramienta. El segundo foco es **guiar mejor al cliente** en su vista (qué tiene que hacer y cómo interactuar).

---

## 1. Usabilidad

| Hallazgo | Severidad | Recomendación |
|---|---|---|
| En la vista de cliente, cómo "pasar" una historia no es obvio (zonas táctiles invisibles). El cartelito "Tocá los costados para pasar" ayuda, pero el cliente igual se confunde con las flechas grandes de los costados (que cambian de publicación, no de frame). | 🟡 Moderada | Agregar flechas/indicadores visibles en la propia historia (como Instagram) y diferenciar claramente "cambiar de frame" (dentro de la pieza) de "cambiar de publicación" (flechas laterales grandes). |
| Dos superficies de navegación para el cliente (tarjetas en el plan + vista completa de la pieza) sin una jerarquía clara de cuál usar para aprobar. | 🟡 Moderada | Dejar el "Revisar guiado" como camino principal y bajar el peso visual del resto, para que el cliente siga un solo flujo. |
| El equipo tiene muchas acciones distribuidas; ya se consolidó la toolbar (bien), pero en la publicación conviven stepper + toolbar + aprobar. | 🟢 Menor | Mantener; solo vigilar que no vuelvan a dispersarse acciones. |
| "Estado de toda la planificación" y acciones destructivas (Eliminar mes) conviven en la misma barra. | 🟢 Menor | Separar visualmente lo destructivo (ya está en rojo; sumar confirmación robusta — ya existe). |

## 2. Jerarquía visual
- **Qué capta el ojo primero (equipo):** el título display del mes (correcto) y el naranja del botón "Compartir con cliente" con glow (correcto, es la acción clave).
- **Qué capta el ojo primero (cliente):** el número grande "1 PARA REVISAR" arriba a la derecha (muy bien, orienta la acción) y el CTA naranja "Revisar guiado".
- **Flujo de lectura:** en el tablero de equipo, las tarjetas de cliente mezclan demasiada info al mismo peso (industria, canales, CM/DG/PM, presupuesto, % resuelto y una lista de estados en texto). El ojo no sabe dónde posarse.
- **Énfasis:** los microlabels en mayúscula + gris tenue compiten entre sí y aplanan la jerarquía. Hay "mucho secundario" y poco primario.

**Recomendación clave:** subir el contraste y tamaño del dato primario de cada tarjeta (nombre + % avance + alerta si hay algo pendiente del cliente) y colapsar el resto (CM/DG/PM, canales) a una línea más tenue o detrás de hover.

## 3. Consistencia
| Elemento | Observación | Recomendación |
|---|---|---|
| Tipografía | Uso muy extendido de 9–11px en mayúscula con letter-spacing para labels. Es estético pero repetitivo y cansa. | Reservar la mayúscula para etiquetas de sección; usar sentence case y 12–13px para texto que se lee, no solo se "escanea". |
| Numeración "01 / 02 / 03" en zonas y "eyebrows" (SISTEMA INTERNO · KRAB-E) | Son recursos decorativos que suman ruido y "sabor plantilla". | Opcional: quitar la numeración 01/02 y algún eyebrow redundante (hay una skill específica, unslop-ui, para esto). |
| Puntos de estado (dots) + texto | Coherentes, bien. | Mantener. |
| Frosted glass (v55+) | Aplicado de forma coherente en barras flotantes y tarjetas. | Bien; mantener el blur solo en capas flotantes (ya se hizo por rendimiento). |

## 4. Accesibilidad
- **Contraste de color:** el texto en `--ke-muted` (gris ~56% sobre fondo #191919) queda **borderline/por debajo** de WCAG AA para texto chico. Afecta a muchos labels y metadatos. **Recomendación:** subir el gris tenue a ~70–75% de opacidad para texto informativo, o aumentar su tamaño.
- **Tamaño de texto:** varios textos funcionales a 9–10.5px. Por debajo de lo cómodo, sobre todo para clientes en desktop y cualquiera en mobile. **Recomendación:** piso de 12px para texto que el usuario debe leer.
- **Áreas táctiles:** los ítems del calendario (9.5px) y los "+" de agregar son chicos para mobile. **Recomendación:** mínimo 40×40px de área efectiva en mobile.
- **Historias — foco y feedback:** al pasar frames, las barras de progreso de arriba quedaban tapadas por el encabezado fijo (ya corregido en v59). Confirmar que ahora se vean las barritas de progreso de la historia.
- **Textos alternativos:** las previews son `<img>` sin `alt`. **Recomendación:** poner `alt` con el título/pieza para lectores de pantalla.

## Lo que funciona bien
- Identidad visual sólida y consistente; se ve profesional y "de agencia".
- La metáfora del **mock de Instagram** para la vista de cliente es excelente: el cliente ve "cómo va a quedar" en un contexto familiar.
- El **"Revisar guiado · N pendiente"** en la vista de cliente es un gran patrón: reduce la decisión a un solo flujo.
- La **toolbar consolidada** + glow en "Compartir con cliente" orientan bien al equipo.
- El **avance del mes** (presupuesto vs planificado + foco de comunicación) es informativo y bien ubicado.

## Recomendaciones priorizadas
1. **Legibilidad (el cambio de mayor impacto):** subir contraste del gris tenue (~70–75%) y poner piso de 12px al texto funcional. Beneficia a TODOS los usuarios y ataca la queja implícita de que "cuesta ver/seguir" (apareció en los reclamos de clientes). 
2. **Guiar al cliente en la historia:** indicadores de "pasar frame" visibles y diferenciados de las flechas de cambiar publicación. Es donde más se confunden (y generó tickets).
3. **Aligerar la tarjeta de cliente en el tablero:** jerarquizar nombre + % avance + alerta de pendiente; mandar el resto a una línea tenue/hover. Baja la carga cognitiva del equipo.
4. **Pulido anti-"plantilla" (opcional):** quitar numeración 01/02 y eyebrows redundantes para un look más limpio y propio.

## Caveats
- Es una crítica heurística sobre capturas en vivo, no un test con usuarios ni una medición automática de contraste pixel a pixel; los valores de contraste son estimados a partir de los tokens de color del CSS.
- Varias observaciones (barras de historia, pub-head) dependen de que v59 ya esté deployado para verse resueltas.
- Confianza global del diagnóstico: 0.8.
