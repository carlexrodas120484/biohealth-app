# Agenda médica — BioHealth – Medicina Avanzada

Agenda para celular y computadora, integrada en la misma app y la misma base que el
módulo clínico: **los pacientes son los mismos** (tabla `pacientes`) y los usuarios
también (tabla `usuarios`). No se borró ni modificó ningún dato existente.

## Módulos

| Módulo | Qué hace |
|---|---|
| **Inicio** | Turnos del día, confirmados, atendidos, por confirmar y cobrado (con señas). Próximos turnos, quién atiende hoy, avisos pendientes de mañana. |
| **Agenda** | Semana con botón por día, filtro por profesional, columna por profesional con turnos cada 30 min: libre, por confirmar, confirmado, atendido, ausente, cancelado. Tocar un horario libre abre el formulario rápido (buscar o registrar paciente). Tocar un turno: cambiar estado, WhatsApp, cobrar, reprogramar, cancelar. Se actualiza sola en todos los dispositivos. |
| **Pacientes** | Búsqueda por nombre, cédula o teléfono. La ficha muestra historial de turnos, pagos y saldo pendiente, con botones Nuevo turno y WhatsApp. |
| **Cobros** | Efectivo, transferencia, tarjeta, QR y señas. Totales por método y período, anulación con motivo (nunca se borra) y saldos pendientes. |
| **WhatsApp** | Confirmación y recordatorio con un toque (mensaje listo para enviar), registro de lo enviado y recordatorio automático configurable (por defecto 24 h antes). |
| **Liquidación** | Porcentaje por profesional o por servicio, vista previa del período, cierre de liquidación (congela los cobros incluidos) y marca de pagada. |
| **Configuración** | Profesionales (especialidad, precio, duración, %, color, horario semanal), jornadas especiales por fecha, servicios, usuarios y roles, mensajes y WhatsApp. |

**Reglas que cuida la base de datos** (no sólo la pantalla): no se pueden superponer
dos turnos del mismo profesional ni del mismo paciente; los cancelados liberan el
horario; un cobro liquidado no se puede modificar; cada rol ve sólo lo que le corresponde.

## Roles

| Rol en la agenda | Valor en `usuarios.rol` | Acceso |
|---|---|---|
| Administrador | `medico_titular` | Todo |
| Secretaría | `recepcion` | Agenda, datos administrativos de pacientes, cobros, caja, WhatsApp y jornadas. Sin datos clínicos, liquidaciones ni auditoría (bloqueado también en la base). |
| Profesional | `medico_invitado` | Sólo su agenda, sus pacientes asignados (con turno suyo o registrados por él), sus cobros y su liquidación. No cambia precios ni registra cobros. |

Se reutilizaron los roles que ya existían para no romper el módulo clínico.

## Precios (Configuración → Servicios)

- Cada servicio tiene nombre, profesional, especialidad, precio, duración, % profesional,
  % BioHealth (= 100 − % profesional) y estado activo/inactivo.
- **Un cambio de precio o de % se aplica sólo a turnos nuevos.** Cada turno guarda al agendarse
  su precio final, el precio de lista y el %; cobros, caja y liquidaciones usan esos datos.
- En *Nuevo turno* el precio y la duración se cargan del servicio. Administración y secretaría
  pueden ajustar el precio de ese turno (queda marcado como ajuste y auditado); el profesional no.
- Un servicio usado en turnos no se puede borrar: se desactiva. Todo cambio queda en
  Configuración → Auditoría (quién, cuándo, valor anterior y nuevo).
- Cobros: la suma de seña + pagos nunca supera el precio final del turno (la seña no se duplica).
  *Cierre de caja* totaliza por método y compara el efectivo contado.

## Seguridad clínica (permisos finales)

Migración: `supabase/migrations/20261217170000_seguridad_clinica.sql`. Pruebas:
`supabase/tests/seguridad_clinica_test.sql`.

**Paciente autorizado** de un profesional: tiene un turno con él, o lo registró él, o tiene
una consulta suya, o una historia clínica iniciada por él.

| Dato | Administrador | Profesional | Secretaría | Sin sesión |
|---|---|---|---|---|
| Datos administrativos del paciente (nombre, cédula, teléfono, dirección) | Todos | Sus pacientes autorizados | Todos | — |
| Datos clínicos del paciente (motivo, antecedentes, alergias, medicación, observaciones) | Leer y editar | Leer y editar, sólo autorizados | — | — |
| Historia clínica, consultas, cuestionarios, síntomas, hallazgos, diagnósticos, IPT, fases, objetivos, planes, nutrición, laboratorios, bioescáner, formulaciones, fórmulas, documentos clínicos | Leer y editar | Leer y editar, sólo autorizados | — | — |
| Firmar o modificar fórmulas | Sí | No | — | — |
| Archivos clínicos en Storage (`<consultorio>/<paciente>/…`) | Sí | Sólo autorizados | — | — |
| Casos clínicos del consultorio (no ligados a un paciente) | Sí | Sí | — | — |
| Registro de auditoría clínica (`auditoria_log`) y de agenda (`auditoria`) | Leer | — | — | — |
| Agenda, turnos y cobros | Todos | Los suyos | Todos | — |
| Liquidaciones | Todas | Las suyas | — | — |

Cómo está aplicado:

- **Todas las tablas públicas tienen Row Level Security.** Ninguna da acceso por defecto.
- **Tablas clínicas, detectadas automáticamente:** son las que tienen `paciente_id`,
  `consulta_id` o `formula_id`; hoy son 29, listadas en `_seguridad_clinica_tablas`. Cada una
  tiene una **política restrictiva** `clinico_por_rol` que se suma a las existentes. Las que no
  tenían reglas de acceso propias, o sólo tenían reglas que nunca funcionaban, reciben la política
  `clinico_acceso`. La detección corre en la migración, así que también cubre tablas creadas a mano
  en producción.
- **Columnas clínicas de `pacientes`:** se quitó el permiso directo sobre ellas a todos los
  usuarios. Sólo se leen y editan por la vista `pacientes_clinicos`, que filtra con la misma regla.
  Si en el futuro se agrega una columna a `pacientes`, hay que darle permiso explícito; si es
  clínica, debe ir sólo en la vista.
- **Funciones RPC security definer** que reciben `p_consulta_id` o `p_paciente_id` (por ejemplo,
  `alertas_seguridad_contextual` y `resolver_alerta_seguridad_formulacion`) verifican el acceso
  antes de responder. Ninguna función security definer se ejecuta sin sesión.
- **Servidor:**
  - las rutas `/api/pacientes/<id>/…` del módulo clínico y sus páginas rechazan a secretaría (403 o
    redirección);
  - las consultas clínicas usan la sesión del usuario, nunca la clave de servicio;
  - `SUPABASE_SERVICE_ROLE_KEY` sólo se usa en el servidor, para crear usuarios y en el envío
    automático de recordatorios.

Cambios de comportamiento a tener en cuenta:

- **`consultas` y `formulas`** tenían reglas basadas en un dato del token de sesión que nunca se
  carga, así que nadie podía leerlas desde la app. Ahora funcionan para administrador y médico
  tratante. Firmar fórmulas sigue siendo sólo del titular.
- **Trigger de auditoría `fn_auditoria`:** fallaba en `formulas` y `fase_asignaciones` (esas
  tablas no tienen `tenant_id`). Quedó corregido.
- **`historias_clinicas`:** tiene una columna nueva, `iniciada_por`. Las historias existentes no se
  modificaron y la columna queda vacía en ellas.
- **Pendiente del módulo clínico, ajeno a la seguridad:** `biblioteca_activos` e `ipt_pesos`
  todavía tienen la misma regla rota de lectura, así que hoy no las lee nadie desde la app.

**Antes de publicar en producción:**
1. Ejecutá las migraciones en orden en un proyecto de prueba (copia de producción).
2. Corré las tres pruebas de `supabase/tests/`.
3. Revisá el *Security Advisor* de Supabase.

## Instalación en Supabase (archivo único)

`BIOHEALTH_INSTALACION_FINAL.sql`, en la raíz del repositorio, reúne en orden las cinco migraciones de
la agenda y la seguridad: `20261217120000`, `150000`, `160000`, `170000` y `180000`. Se regenera con
`python3 scripts/generar_instalacion_final.py`.

- Corre en una sola transacción. Ante cualquier error, se revierte entero y la base queda como estaba.
- Antes de cambiar nada, verifica el esquema (tablas, columnas, roles, extensión `btree_gist` y nombres
  en conflicto). Si algo no coincide, se detiene y lista los problemas.
- Toma una huella de todas las tablas existentes y, al final, exige que los datos previos sigan
  idénticos. Si no, revierte.
- No borra ni sobrescribe datos, no elimina tablas ni columnas y no desactiva RLS.
- Se puede ejecutar más de una vez: no duplica profesionales, servicios ni precios.
- Registra las migraciones en `supabase_migrations.schema_migrations` (si esa tabla existe), para que
  `supabase db push` no las repita.
- Termina mostrando 10 verificaciones:
  - las 9 primeras deben decir **OK**;
  - la 9 (prueba real con una cuenta de secretaría) puede decir *OMITIDA* si no hay usuarios de
    secretaría o si el editor no permite cambiar de rol;
  - la 10 es informativa.

### Respaldo y recuperación

**Antes de instalar:**
1. Revisá en Supabase → Database → Backups si tu plan ofrece respaldos o recuperación a un punto en el
   tiempo (PITR), y confirmá que haya uno reciente.
2. Hacé además un respaldo propio desde tu computadora, sin pegar la contraseña en ningún chat:
   `pg_dump "<cadena de conexión de Supabase → Connect>" -Fc -f biohealth_antes_agenda.dump`
   (o `npx supabase db dump -f biohealth_antes_agenda.sql`).
3. Lo ideal: restaurar ese respaldo en un proyecto de prueba, ejecutar ahí primero el archivo final y
   probar la app contra ese proyecto.

**Si la instalación falla:** no hay que hacer nada. La transacción se revierte sola; leé el mensaje,
corregí la causa y volvé a ejecutar.

**Si se instaló pero hay que volver atrás:** restaurá el respaldo con `pg_restore` (o con la
recuperación de Supabase) en un proyecto nuevo, verificá y recién entonces reemplazá. La app de
producción no cambia mientras la rama `agenda-medica` no se publique.

## Puesta en marcha (una sola vez)

1. **Base de datos:** seguí la sección *Instalación en Supabase* de abajo, con el archivo único
   `BIOHEALTH_INSTALACION_FINAL.sql` y con un respaldo previo.
2. **Variables en Vercel** (Settings → Environment Variables), además de las que ya tenés:
   - `SUPABASE_SERVICE_ROLE_KEY` — necesaria para crear usuarios desde Configuración → Usuarios.
   - `CRON_SECRET` — cualquier texto largo al azar; activa el recordatorio automático diario.
   - `WHATSAPP_TOKEN` — opcional, sólo si conectás la API de WhatsApp Business.
3. **Publicar** esta rama (`agenda-medica`) en Vercel.
4. **Revisar los datos precargados** en Configuración → Profesionales y → Servicios. Los horarios,
   duración (30 min) y porcentajes (70 %) son valores iniciales para editar. Precios precargados:
   Dr. Carlos Rodas — consulta clínica Gs. 150.000, ortomolecular Gs. 250.000; Dra. Rosa Orrego —
   psiquiátrica Gs. 200.000; Lic. Belén Rodas — nutricional Gs. 150.000; Dra. Tanya Ramírez —
   ginecológica Gs. 150.000, PAP Gs. 160.000; Dr. Alan Bernal — ecografías ginecológica, obstétrica,
   abdominal y renal Gs. 200.000, morfológica Gs. 250.000. Los demás profesionales: Gs. 150.000.
   Al elegir un servicio en un turno se carga su precio, y se puede ajustar en ese turno.
   La Dra. Alesia Rivarola y el Dr. Charly Alcaraz no tienen horario fijo: se cargan con
   *Jornadas especiales* en la fecha en que vienen. Las especialidades de Lic. Maira Barreto
   y Mgter. Julia Jacquet quedaron "por definir".
5. **Usuarios.** Tu usuario actual (médico titular) ya es Administrador. Creá a secretaría y
   a los profesionales en Configuración → Usuarios, y vinculá cada profesional a su usuario.

## Instalar en el celular (PWA)

- **iPhone:** abrir la app en Safari → botón Compartir → *Agregar a inicio*.
- **Android:** abrir en Chrome → menú ⋮ → *Instalar aplicación*.
- **Computadora:** en Chrome/Edge, ícono de instalar en la barra de direcciones.

## Recordatorios automáticos

- Vercel ejecuta `/api/cron/recordatorios?modo=diario` todos los días a las 18:00 (Asunción)
  y cubre los turnos hasta el final del día siguiente (`vercel.json`).
- Sin API de WhatsApp Business, cada turno queda marcado en la sección WhatsApp como
  "pendiente de envío manual" para mandarlo con un toque.
- Con API: en Configuración → Clínica y WhatsApp cargá el *Phone number ID* y el nombre de una
  plantilla aprobada por Meta con 4 variables en este orden: paciente, profesional, fecha, hora.
- Para enviar exactamente N horas antes en vez de una vez al día, programá una llamada por hora
  desde Supabase (pg_cron + pg_net) a `/api/cron/recordatorios` con el encabezado
  `Authorization: Bearer <CRON_SECRET>`.

## Pruebas

- `npm test` — incluye `tests/agenda/` (zona horaria America/Asuncion, guaraníes, WhatsApp,
  grilla de 30 min, saldos, recordatorios automáticos).
- `supabase/tests/agenda_rls_test.sql`, `agenda_precios_test.sql` y `seguridad_clinica_test.sql`
  se corren sobre una base de prueba vacía. Cubren superposición, precios históricos, señas,
  saldos, caja, liquidación y auditoría. La de seguridad clínica carga una fila en cada tabla
  clínica y verifica, tabla por tabla, que secretaría recibe 0 filas y no puede escribir, que el
  médico tratante sí accede, que un profesional sin turno, otro consultorio y un usuario sin
  sesión no acceden, que Storage y las funciones RPC aplican la misma regla, y que no queda
  ninguna tabla sin RLS.

## Notas

- La tabla anterior `agenda_turnos` se dejó intacta; la agenda nueva usa `turnos`.
- Al probar todas las migraciones desde cero se detectaron dos problemas previos, ajenos a la
  agenda: `0013_nutricion_control.sql` usa una función inexistente (ya corregido por 0021) y
  `20260909012000_resolver_alertas_seguridad_formulacion.sql` modifica la tabla
  `evaluaciones_seguridad_formulacion`, que ninguna migración crea.
