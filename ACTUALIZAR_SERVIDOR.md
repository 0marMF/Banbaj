# Actualizar el servidor (BNABAJ_486)

Esta guía lleva tu base (`BNABAJ_486` en `STCSVASIGNAC044\MULTISQLSERVER`) a la versión actual de `main`. Todos los scripts de `sql/` se pueden volver a correr sobre una base con datos: crean solo lo que falta y reemplazan los procedimientos.

Tiempo aproximado: 20 minutos, sin contar la migración.

## Cambios de diciembre 2026 (qué hacer en el servidor)

Si tu servidor tiene una versión anterior a diciembre de 2026, estos son los cambios y lo que hay que hacer con cada uno. Todos ya están en `main`; los pasos generales siguen más abajo (sección *Pasos*).

### Resumen rápido

| # | Cambio | Qué corres en el servidor |
| --- | --- | --- |
| 1 | Fechas del día en la primera asignación del mes, por base maestra | `30_sp_asignacion.sql` y la semilla `90_semilla_486.sql` (parámetro `ASIG_FECHAS_INICIO_MES`) |
| 2 | Todo lo que genera Banbaj queda en la carpeta de la corrida; ya no se escribe en `Q:` ni en `Cyber_00` | `52_sp_exportar.sql`, `77_sp_retiro_automatico.sql`, `78_sp_automatico.sql`, `85_sp_pruebas_entorno.sql` y la semilla |
| 3 | Script para borrar lo que ya no se usa | `sql/instalacion/08_limpiar_salidas_retiradas.sql` (una vez) |
| 4 | Diagnóstico con el error completo y resultado `PARA_COPIAR` | `87_sp_diagnostico.sql` |
| 5 | Credencial propia para el 192.168.50.51 (`PNM_SQL`) | `74_sp_cyber.sql`, capturar `PNM_SQL` y `EXEC cfg.sp_telbaj_conectar;` |
| 6 | El `SCBPAG.TXT` de la actualización va por CUENTA2 (486-folio), no por la cuenta del banco | La semilla `90_semilla_486.sql` (y `40_sp_actualizacion.sql`) |
| 7 | Tras la actualización, las vistas y tablas de AEM y MIS se vuelven a refrescar cada vez que algo cambia después | `79_sp_vistas_usuario.sql`, `78_sp_automatico.sql`, `77_sp_retiro_automatico.sql` y `30_sp_asignacion.sql` |
| 8 | Los correos usan el morado de BanBajío del sitio bb.com.mx (`#583b95`) en lugar del magenta (`#a54686`) | `25_sp_correo.sql` y la semilla `90_semilla_486.sql` (plantillas) |
| 9 | Saldos de temporada (descuentos navideños): de noviembre a febrero SALDO1 = descuento del mes, SALDO2 = del mes siguiente, SALDO3 = 0 | `01_esquemas_tablas.sql`, `20_sp_comunes.sql`, `22_sp_validacion_entrada.sql`, **`24_sp_temporada.sql` (nuevo)**, `40_sp_actualizacion.sql`, `60_sp_orquestadores.sql`, `87_sp_diagnostico.sql` y la semilla; luego encender `SALDOS_TEMPORADA` |
| 10 | Validación de saldos por cuenta de cada asignación: con dos asignaciones el mismo día, los saldos de una ya no confirman la otra | `01_esquemas_tablas.sql`, `72_sp_seguimiento.sql` y `76_sp_arribo_cyber.sql` |
| 11 | En el DAT la columna `CUENTA` muestra la cuenta creada (en TDC la armada) y la llave única pasa a la columna `RIESGO` | `05_tabla_dat_486.sql` (hace el cambio una sola vez), `20`, `24`, `27`, `30`, `32`, `40`, `45`, `46`, `70`, `77`, `80`, `87` y la semilla |
| 12 | Consultas de validación de saldos de temporada y de la llave | `sql/instalacion/10_validar_temporada_y_llave.sql` (solo lee) |
| 13 | Volver a correr la semilla ya no apaga la temporada: conserva `SALDOS_TEMPORADA` y sus parámetros | `90_semilla_486.sql` |
| 14 | El DAT actualizado en TXT (`DAT486_<aaaammdd>.txt`, separado por `\|`) al terminar la actualización y cada asignación | `50_sp_salidas.sql` y la semilla |
| 15 | Recordatorio para subir los saldos (`RECORDATORIO_SALDOS_486`) mientras el SCBSDOS no se ve en CYBER | `76_sp_arribo_cyber.sql` y la semilla |
| 16 | Continuar a mano lo que hace el job después de la actualización y la asignación (`ops.sp_continuar_a_mano`) | `78_sp_automatico.sql` y `sql/instalacion/11_continuar_a_mano.sql` |
| 17 | Job por pasos (actualización, cuadre, asignación, arribo y correos) | `60_sp_orquestadores.sql` y `sql/instalacion/02_crear_job_486.sql` |
| 18 | Bases atrasadas y segunda base del mismo segmento: corren solas con la fecha de su nombre | `10_funciones.sql`, `20_sp_comunes.sql`, `30_sp_asignacion.sql`, `60`, `76`, `78` y la semilla |
| 19 | Bitácora con cómo se ejecutó (`JOB` o `MANUAL`) y qué usuario | `01_esquemas_tablas.sql` |
| 20 | Reenvío a mano de correos que no salieron y aviso del job | `03_correo.sql`, `25_sp_correo.sql` y `60` |
| 21 | Un usuario por persona del equipo de asignaciones | `sql/instalacion/04_accesos_remotos.sql` |
| 22 | El job se bloquea si un paso falla y espera a que alguien lo revise y lo libere | **`62_sp_controles.sql` (nuevo)**, `60_sp_orquestadores.sql` y `sql/instalacion/02_crear_job_486.sql` |
| 23 | No se lee un archivo que todavía se está copiando (10 minutos sin cambios) | `20_sp_comunes.sql`, `60`, `62` y la semilla (`ARCHIVO_MIN_ESTABLE`) |
| 24 | Una base con menos del 50 % de las cuentas de la anterior del mismo segmento detiene la asignación | `20_sp_comunes.sql` y la semilla (`ASIG_MIN_PCT_BASE_ANTERIOR`) |
| 25 | Cuadre de conteos de cada asignación | `60` y `62` |
| 26 | Los archivos escritos se vuelven a contar en disco | `52_sp_exportar.sql` y `62` |
| 27 | Verificación en CYBER de saldos, vencido, pago mínimo, PVS y retiro | `62`, `77_sp_retiro_automatico.sql`, `78_sp_automatico.sql` y la semilla (`CYBER_VERIFICAR`) |
| 28 | Historial de cambios de parámetros y de cambios a mano en el DAT | `62` y la semilla |
| 29 | Conciliación diaria DAT contra CYBER | **`64_sp_cierre_y_mantenimiento.sql` (nuevo)** |
| 30 | Correo de cierre del día (paso 6 del job) | `64`, `60`, `sql/instalacion/02_crear_job_486.sql` y la semilla (plantilla `CIERRE_DIARIO_486`, `CIERRE_DIARIO_HORA`) |
| 32 | Los archivos de salida se quedan en `C:\Confidencial\BANBAJ\486\SALIDAS\` (se probó D: y la generación de archivos falló; se regresó) | La semilla (`RUTA_SALIDA`), `52`, `64`, `66`, `76`, `78`, `85` |
| 36 | La carpeta de entrada pasa de `Q:\CYBER\C_486\` a `C:\Confidencial\BANBAJ\486\ENTRADAS\<año>\<mes>\<día>\` | La semilla (`cfg.ARCHIVO.RUTA`), `10`, `20`, `03`, `87` |
| 37 | La primera asignación del mes ya no se confunde: si el DAT ya tiene cuentas del segmento con fecha de asignación del mes, no cambia fechas; script para regresar las fechas de una corrida | `30` y **`sql/instalacion/13_corregir_fecha_asignacion.sql` (nuevo)** |
| 38 | El diagnóstico muestra los errores de CYBER con su mensaje completo y qué hacer | `87_sp_diagnostico.sql` |
| 39 | Plano `SCBPAG_FALTANTES.TXT` con los pagos que no subieron a CYBER | `72_sp_seguimiento.sql`, `78_sp_automatico.sql` y la semilla (salida `SCBPAG_FALTANTES`) |
| 40 | Si falla algo en CYBER, la bitácora dice qué bloque, cuántas sentencias ya quedaron y el inicio del bloque | `76_sp_arribo_cyber.sql` |
| 41 | Compatibilidad con SQL Server 2017 (la versión del servidor): fallaban RETIRO ARCHIVOS y EXPORTAR AUTOMATICO con el error de `string_agg` | `20_sp_comunes.sql`, `52_sp_exportar.sql` |
| 42 | Stores de Banbaj en CYBER: el diagnóstico dice cuál falta y el arribo se detiene antes de tocar CYBER si su store no está | `76_sp_arribo_cyber.sql`, `87_sp_diagnostico.sql` |
| 43 | SQL Server 2017, segunda parte: RETIRO ARCHIVOS seguía fallando con `string_agg`. Además, los stores de teléfonos de CYBER no compilaban (ORA-00904 "SQLERRM") | `52_sp_exportar.sql`, `66_sp_dba.sql`, `76_sp_arribo_cyber.sql`, `78_sp_automatico.sql`, `80_sp_migracion.sql`, `87_sp_diagnostico.sql`; en CYBER: `cyber/486/oracle/JSP_TEL_REMESA_486_BANBAJ.sql` y `JSP_TELEFONOS_DEPURA_486.sql` |
| 44 | Corrida en silencio: asignación o actualización sin correos a Operación y AEM y/o sin CYBER (`@sin_correos`, `@sin_cyber`) | `01_esquemas_tablas.sql`, `10_funciones.sql`, `20_sp_comunes.sql`, `25_sp_correo.sql`, `60_sp_orquestadores.sql`, `62_sp_controles.sql`, `76_sp_arribo_cyber.sql` y la semilla (parámetro `CORREO_LISTAS_SILENCIO`) |
| 45 | Reportes a Operación (DAT, teléfonos y correos) al terminar cada asignación y actualización: CSV en ZIP con la contraseña del 50.53, como `dat486.prg` | `01_esquemas_tablas.sql`, `52_sp_exportar.sql`, `56_sp_reportes_operacion.sql` (nuevo), `60_sp_orquestadores.sql` y la semilla |
| 46 | Reportes a Operación: corrige el error de MS DTC (las lecturas a CYBER y al 50.53 ya no piden transacción distribuida) y el correo de hallazgo con `{{TIPO}}` sin llenar | `56_sp_reportes_operacion.sql` |
| 47 | Reportes a Operación: si no se puede bajar de CYBER no se mandan (antes salían sin teléfonos, estatus ni fechas); consulta para validarlo | `56_sp_reportes_operacion.sql` |
| 48 | Reportes a Operación: la bajada de `RPT_DAT_486_1` fallaba con "String or binary data would be truncated"; teléfonos y ETIQUETA5 del DAT de Banbaj y ESTATUS de DELQMST | `01_esquemas_tablas.sql`, `56_sp_reportes_operacion.sql` y la semilla |
| 49 | El equipo de Asignaciones va en copia oculta en todos los correos que salen a otras listas | `25_sp_correo.sql` y la semilla (parámetro `CORREO_CCO_EQUIPO`) |
| 50 | Reportes a Operación: error con `c03` en la bajada de ACTFIL (consultas en desorden) | `56_sp_reportes_operacion.sql` |
| 51 | Bajadas de CYBER de los reportes configurables (`cfg.CYBER_BAJADA`): de qué tabla y con qué consulta; ACTFIL opcional mientras no haya permiso | `01_esquemas_tablas.sql`, `56_sp_reportes_operacion.sql` |
| 52 | SEG_CICLO (`TRAMO`) ya no se actualiza en las asignaciones: se queda el del alta (solo `SEG` cambia); script para regresar las cuentas ya cambiadas | `30_sp_asignacion.sql`, `90_semilla_486.sql`, `instalacion/14_restaurar_tramo_inicial.sql` |
| 53 | Reporte DAT a Operación con el mapeo oficial `ETIQUETADO_ALIAS` (SEG_CICLO, ETIQUETA3, ETIQUETA2, ETIQUETA4, LEYENDA, CLASIFICA, ETIQUETA10) | `90_semilla_486.sql` |
| 54 | Base de fuera para cruces: tabla `dat.CRUCE_486` y `ops.sp_cargar_cruce_486` (carga `c:\486.csv`) | `58_sp_cruce.sql` |
| 55 | Nuevas rutas: entradas en `C:\Confidencial\BANBAJ\486\ENTRADAS\` y salidas en `C:\Confidencial\BANBAJ\486\SALIDAS\` | `90_semilla_486.sql` (y los scripts con la ruta por omisión) |
| 56 | Gescar de teléfono erróneo (`SCBACTH_TELERR.TXT`), solo con los erróneos nuevos | `01_esquemas_tablas.sql`, `10_funciones.sql`, `35_sp_respaldo.sql`, `45_sp_telefonos.sql`, `76_sp_arribo_cyber.sql`, `90_semilla_486.sql` |
| 57 | Teléfonos como Fox: lo que no está en el plan de numeración sube como fijo (`TEL_EXIGIR_PNM = 0`); vacíos y ceros no cuentan como erróneos | `45_sp_telefonos.sql`, `90_semilla_486.sql` |
| 58 | Folios nuevos en el mismo orden que Fox (paso.prg) y script para alinear los que ya quedaron distintos | `30_sp_asignacion.sql`, `instalacion/15_alinear_folios_fox.sql` |
| 33 | Log del DAT campo por campo: quién, qué ejecutó, qué cuenta, qué campo, antes y después | `20`, `35`, `62` y la semilla (`DAT_LOG_MAX_FILAS`) |
| 34 | Administración de la base: respaldo del log cada hora, restaurar a una hora, espacio en D:, job propio "Banbaj 486 administrador BD" (revisión diaria e índices) | **`66_sp_dba.sql` (nuevo)**, `64`, **`sql/instalacion/12_administracion_bd.sql` (nuevo)**, `02` y la semilla |
| 35 | Aviso si el Agente se detiene o el job deja de correr | `66`, `60` y **`tools/vigilar_job_486.cmd` (nuevo, Programador de tareas)** |
| 31 | Respaldo diario de la base en `D:\Respaldos_BD_BNBJ\`, retención de datos viejos y prueba de restauración (jobs diario y semanal) | `64`, `02_crear_job_486.sql`, `85`, `87` y la semilla (`RESPALDO_BD_RUTA` = `D:\Respaldos_BD_BNBJ\`, `RETENCION_*`, `RESPALDO_BD_*`) |

Lo más sencillo es correr todos los scripts de `sql/` en orden (paso 2), que incluye todos los anteriores, y después hacer lo de los puntos 3 y 5.

### 1. Fechas del día en la primera asignación del mes

- En la **primera asignación OK del mes de cada base maestra** (TDC, Consumo, Hipotecario), las cuentas que ya existían y vienen en esa base reciben `FE_ASIG` = `FE_REC` = fecha de la corrida, y `FE_REG` = fecha + `DIAS_FE_REG` (30 días).
- **Cada base lleva su propio primero de mes.** Si Consumo llega primero, solo cambian las cuentas de Consumo; TDC conserva sus fechas hasta su propia primera asignación del mes, aunque llegue en la misma corrida que otra base.
- Las asignaciones siguientes del mes no tocan esas fechas. Una asignación revertida no cuenta: la siguiente vuelve a ser la primera.
- Las cuentas nuevas ya recibían la fecha del día; no cambian.
- Con las fechas nuevas, esas cuentas viajan a CYBER en el `SCBSDOS` (`U1ASIGDTE` y `U1FEDEV`).
- Parámetro `ASIG_FECHAS_INICIO_MES` (`1` = encendido, de fábrica). Para apagarlo:
  ```sql
  UPDATE cfg.PARAMETRO SET VALOR = N'0' WHERE CLIENTE = '486' AND CLAVE = 'ASIG_FECHAS_INICIO_MES';
  ```
- Cada vez que se aplica queda en la bitácora el paso `ASIG FECHAS MES` con las bases afectadas.
- `ops.sp_diagnostico` muestra si está encendido y, por cada base, cuál fue su primera asignación del mes y cuántas cuentas quedaron con esa fecha de recepción (o "Aún no llega este mes").

### 2. Salidas solo en la carpeta de la corrida

Todo lo que genera Banbaj queda en `C:\Confidencial\BANBAJ\486\SALIDAS\<AAAAMMDD>_corrida<ID>\` (parámetro `RUTA_SALIDA`):

| Antes | Ahora |
| --- | --- |
| ZIP de retiros en `C:\RETIROS_PAG_486_<fecha><hora>.zip` (parámetro `CARPETA_ZIP`) | En la carpeta de la corrida, mismo nombre y misma contraseña (`ZIP_RETIROS`); se sigue mandando en el correo de devolución |
| Copia del DAT para MIS `DAT486_<fecha>.csv` en `\\192.168.50.13\q\MIS\SERTEC98\CLIENTES\486\` (parámetro `RUTA_MIS`) | Ya no se genera. En `Q:` no se escribe nada |
| Devolución `MX_G1MCT_DVBJIG_<fecha>_<hora>` para copiar a `\\192.168.50.1\Cyber_00\dev\` (parámetro `RUTA_DEVOLUCION_CYBER`) | Ya no se genera. AEM toma los retiros del día de su vista `aem.RETIROS_HOY` |
| Scripts de CYBER en `cyber\` | Sin cambios |

- De `Q:` solo se **leen** las bases del banco: `C:\Confidencial\BANBAJ\486\ENTRADAS\<año>\<mes>\<día>\`. La cuenta del servicio de SQL Server necesita **Lectura** ahí y **Modificar** en `RUTA_SALIDA`; ya no necesita escribir en `Q:`, en `C:\` ni en `Cyber_00`.
- El cierre del retiro (`ops.sp_retiro_cerrar`) quedó en dos pasos: *archivos, ZIP y correo* y *RETIRO en CYBER*. Ya no existe el paso `RETIRO DEVOL CYBER`, y el correo de archivos listos ya no pide copiar nada a `Cyber_00`.
- La semilla ya no crea los parámetros `RUTA_MIS`, `CARPETA_ZIP` ni `RUTA_DEVOLUCION_CYBER`, ni las salidas `DAT_MIS_*` y `DEVOL_CYBER`. **No los repongas** en el paso 3.
- El modo de prueba de entorno (`ops.sp_prueba_modo`) solo redirige `RUTA_SALIDA`.

### 3. Borrar lo que ya no se usa (`08_limpiar_salidas_retiradas.sql`)

Se corre **una vez**, después del paso 2:

1. Ábrelo y córrelo como viene (`@confirmar = 0`): solo muestra lo que borraría.
2. Cambia a `@confirmar = 1` y vuelve a correrlo.
3. Opcional: con `@borrar_zips_c = 1` también borra los ZIP viejos `C:\RETIROS_PAG_486_*.zip` (necesita `xp_cmdshell`). Si no, bórralos a mano: traen datos de clientes.

Borra:
- los parámetros `RUTA_MIS`, `CARPETA_ZIP` y `RUTA_DEVOLUCION_CYBER`;
- las salidas `DAT_MIS_*` y `DEVOL_CYBER` (`cfg.SALIDA_ARCHIVO`, `cfg.SALIDA`) y sus líneas de corridas pasadas (`ops.SALIDA_LINEA`);
- la vista `ops.v_DAT_486_MIS`.

No toca el DAT, el histórico, la bitácora ni la carpeta de MIS en `Q:` (los `DAT486_*.csv` viejos los borra MIS si quiere). Si hay una corrida en proceso se detiene sin borrar nada (error 50960). Si se corre otra vez y ya no hay nada, no hace nada.

### 4. Diagnóstico con el error completo

`ops.sp_diagnostico` ahora entrega cada error completo para poder pedir ayuda:

- **Columna `ERROR_COMPLETO`:** en cada renglón que falla trae el error tal como lo da SQL Server (Msg, nivel, estado, procedimiento, línea y texto completo, sin recortar) y lo que se estaba probando: la consulta al servidor vinculado, la ruta del archivo o el comando de 7-Zip (con la contraseña oculta). Si falla el ZIP de prueba trae la salida completa de 7-Zip; en los pasos con error de la bitácora, el mensaje completo del último error de cada paso.
- **Resultado `PARA_COPIAR`** (el último): un solo texto con servidor, base, usuario, versión de SQL Server, el resumen y todos los AVISO/FALLA con su valor, qué hacer y su error completo. El mismo texto sale en la pestaña *Mensajes*, renglón por renglón.
- Si el diagnóstico mismo truena a la mitad, entrega lo que alcanzó a revisar y un renglón FALLA que dice en qué sección se detuvo y con qué error.
- La revisión de carpetas y del ZIP ahora se hace solo en `RUTA_SALIDA`.

Para pedir ayuda:
1. En SSMS, con la salida en Cuadrícula: `EXEC ops.sp_diagnostico;`
2. Clic en la celda de `PARA_COPIAR` → Copiar, y pégalo.
3. Si el error es de un servidor vinculado (CYBER, 50.53 o 50.51), copia también la pestaña *Mensajes*: ahí SQL Server deja el mensaje del proveedor (por ejemplo `ORA-12154`), que no se puede capturar dentro del store.

### 5. Credencial propia para el 192.168.50.51

Los SQL Server 192.168.50.53 (quejas de teléfonos) y 192.168.50.51 (plan de numeración) tienen usuarios y contraseñas distintos, así que cada vínculo usa su propia credencial:

| Servidor vinculado | Para qué | Credencial |
| --- | --- | --- |
| `[192.168.50.53]` | Quejas (telbaj, telbaj1, TENOVA1) | `CYBER_SQL` |
| `[192.168.50.51]` | Plan de numeración (`PNM_TABLA`) | `PNM_SQL` (nueva). Si no está capturada, usa `CYBER_SQL` como antes |

Después de correr `74_sp_cyber.sql`:

```sql
USE [BNABAJ_486];
INSERT INTO cfg.CAPTURA_CREDENCIAL (SISTEMA, USUARIO, CLAVE) VALUES ('PNM_SQL', N'usuario 50.51', N'contraseña 50.51');
-- si hace falta corregir la del 50.53:
-- INSERT INTO cfg.CAPTURA_CREDENCIAL (SISTEMA, USUARIO, CLAVE) VALUES ('CYBER_SQL', N'usuario 50.53', N'contraseña 50.53');
EXEC cfg.sp_telbaj_conectar;                 -- recrea los dos vínculos; dice qué usuario y credencial quedó en cada uno
SELECT TOP (1) 1 AS CONEXION_50_53 FROM OPENQUERY([192.168.50.53], 'select 1 as x');
SELECT TOP (1) 1 AS CONEXION_50_51 FROM OPENQUERY([192.168.50.51], 'select 1 as x');
EXEC ops.sp_telefonos_refrescar_cyber;       -- vuelve a leer quejas y plan de numeración
SELECT COUNT(*) AS RANGOS FROM cfg.PLAN_NUMERACION;   -- debe ser > 0
```

- Capturar otra vez una credencial reemplaza la anterior; después siempre corre `EXEC cfg.sp_telbaj_conectar;`.
- `ops.sp_diagnostico` muestra si `PNM_SQL` está capturada y, si un servidor rechaza el usuario, dice cuál credencial corresponde.
- En una instalación nueva, `03_parametros_y_credenciales.sql` ya pide por separado el usuario y la contraseña del 50.53 y del 50.51.

### 6. SCBPAG por CUENTA2

- El `SCBPAG.TXT` que genera la actualización ahora lleva en la posición de la cuenta (25 caracteres, después de `5001`) la **CUENTA2** (`486-folio`), como la carga CYBER. Antes llevaba la cuenta del banco (en TDC la armada, en Consumo e Hipotecario el crédito).
- El resto del renglón no cambia: 104 posiciones, fecha de pago, importe, `pbank`, `SERTEC`, fecha de registro y `PAGO`.
- Si un pago no cruza con el DAT ni con el histórico (no tiene CUENTA2), va el crédito tal como llegó y queda el AVISO de siempre en la bitácora (`ACT PAGOS`).
- El cuadre de pagos contra CYBER ya comparaba por CUENTA2; no cambia. Los pagos ya arribados se siguen reconociendo igual, así que no se repiten.
- Se aplica al volver a correr la semilla (`cfg.SALIDA` del `SCBPAG`). Para revisarlo sin correr todo:
  ```sql
  SELECT EXPRESION FROM cfg.SALIDA WHERE CLIENTE = '486' AND ARCHIVO = 'SCBPAG' AND CAMPO = 'CUENTA';   -- ISNULL(d.CUENTA2, d.CUENTA)
  ```

### 7. Vistas de AEM y MIS al día después de la actualización

`aem.DAT_486`, `aem.RETIROS_HOY` y `mis.DAT_486` ya se refrescaban al terminar la actualización. Ahora también se vuelven a refrescar cuando algo cambia **después** de ese refresco:

| Qué cambia después | Paso en la bitácora |
| --- | --- |
| Los scripts de saldos, vencido, pago mínimo y PVS/REE en CYBER se corren a mano (`EXEC ops.sp_act_cyber <corrida>;`) | `VISTAS USUARIO ACT CYBER` |
| El retiro se aplica a mano (`EXEC ops.sp_retiro <corrida>;`) | `VISTAS USUARIO RETIRO` |
| El RETIRO en CYBER se cierra a mano (`EXEC ops.sp_retiro_cerrar <corrida>, @con_cyber = 1;`) | `VISTAS USUARIO RETIRO CYBER` |
| El cuadre automático de pagos termina (los pagos del SCBPAG ya están en CYBER, o llegó la hora límite) | `VISTAS USUARIO PAGOS` |

- **Cada corrida del día refresca una vez la suya:** la actualización al terminar y cada asignación al terminar (si ese día llegan una, dos o ninguna). Si solo llega actualización, solo se refresca por ella; con más de una asignación, se refresca por cada una y la última deja la foto más reciente.
- Los refrescos por cambios posteriores los hace `ops.sp_vistas_usuario_tras_cambio`. Solo refresca si esa corrida ya tuvo su refresco (`VISTAS USUARIO`), para no repetir el mismo refresco dentro de la corrida.
- Respeta el parámetro `VISTAS_USUARIO` (si está en 0, no hace nada). Si falla, la corrida no cambia y queda el error en la bitácora y el hallazgo de siempre.
- Las tablas se rearman aparte y se cambian de golpe: AEM y MIS nunca las ven vacías ni a medias.
- A mano, como siempre: `EXEC ops.sp_vistas_usuario_refrescar <corrida>, @forzar = 1;`

### 8. Color de los correos

- El color principal de los correos (encabezado, títulos y encabezados de tabla) pasó del magenta `#a54686`, que se veía rosa mexicano, al morado del sitio de BanBajío `#583b95`. El morado oscuro de los enlaces es `#42296f` y el rojo `#ed1c24` de la firma no cambia.
- Se aplica al volver a correr `25_sp_correo.sql` (tablas dentro de los correos) y la semilla `90_semilla_486.sql` (cuerpo de las plantillas).

### 9. Saldos de temporada (descuentos navideños)

Regla completa, respuestas de Cristian y operación: documento **"Saldos de temporada Banbaj 486"** (`docs/SALDOS_TEMPORADA_486.md`).

| Mes de la corrida | SALDO1 | SALDO2 | SALDO3 |
| --- | --- | --- | --- |
| Noviembre | columna habitual de 1 pago | DICIEMBRE | 0 |
| Diciembre | DICIEMBRE | ENERO | 0 |
| Enero | ENERO | FEBRERO | 0 |
| Febrero | FEBRERO | 0 | 0 |
| Marzo en adelante | habitual de 1 pago | plazos | SALDO2 / 3 |

- Solo TDC y Consumo. En temporada ya no se exige la columna de plazos (el banco no la manda).
- **Asignación:** las cuentas nuevas y las existentes que vienen en la base toman los descuentos y van a CYBER en el SCBSDOS.
- **Actualización:** cada día recalcula SALDO1-3 con el mes de la corrida y el último renglón de la base maestra de cada cuenta; lo que cambia (sobre todo al cambiar de mes) sube a CYBER en el script `ACT_PVS_REE` con el formato del SCBSDOS.
- El último renglón de la base maestra por cuenta ahora se guarda después de la homologación: Consumo también queda guardado (antes no, porque su llave RIESGO es derivada), y una corrida que se detiene en la validación ya no lo deja.
- Avisos en la bitácora (`SALDOS TEMPORADA`) si está apagada y la base trae columnas de mes, si está encendida fuera de temporada o si falta la columna de un mes. `ops.sp_diagnostico` muestra el estado.

Pasos en el servidor, después de correr los scripts de `sql/` y la semilla:

```sql
USE [BNABAJ_486];
-- 1. (una vez) tipo de dato de los campos de CYBER que escribe la actualización
SELECT * FROM OPENQUERY([CYBER], 'select column_name, data_type, data_length from all_tab_columns
 where owner = ''RCVRY'' and table_name = ''UDA1'' and column_name in (''U1ACTASIG'',''U1VDOASIG'',''U1MINASIG'',''U1USO1'',''U1USO2'',''U1USO3'')');
-- 2. Encender la temporada (la semilla la deja en 0)
UPDATE cfg.PARAMETRO SET VALOR = N'1' WHERE CLIENTE = '486' AND CLAVE = 'SALDOS_TEMPORADA';
-- 3. Opcional: el último día del mes, desde las 15:00 ya cuenta el mes siguiente
-- UPDATE cfg.PARAMETRO SET VALOR = N'15:00' WHERE CLIENTE = '486' AND CLAVE = 'SALDOS_TEMPORADA_HORA_CAMBIO';
-- 4. Después de la siguiente asignación: qué columnas tomó cada base
SELECT * FROM ops.TEMPORADA_SALDOS ORDER BY ID_CORRIDA DESC;
```

Al terminar febrero: `UPDATE cfg.PARAMETRO SET VALOR = N'0' WHERE CLIENTE = '486' AND CLAVE = 'SALDOS_TEMPORADA';` (si se queda encendida en marzo, se usan las columnas habituales y queda aviso).

### 10. Validación de saldos por cuenta (dos asignaciones el mismo día)

Antes el arribo contaba **todas** las cuentas activas del 486 con `DMHOSTUP` del día y las comparaba contra el número de renglones del SCBSDOS. Si llegaba una segunda asignación de otro segmento con igual o menos cuentas, los saldos de la primera la daban por subida antes de tiempo. Como `DMHOSTUP` es tipo `DATE` y las horas vienen en 0, la validación ahora es por cuenta y por fecha:

- Banbaj baja el `DMHOSTUP` de cada cuenta activa (columna nueva `HOSTUP` en `stg.CYBER_DELQMST_ACT`, con la misma consulta de DELQMST que ya hacía, sin consulta extra a CYBER). `stg.CYBER_HOSTUP` sigue con el resumen por fecha, como el `val.txt`.
- Una asignación tiene sus saldos arriba cuando al menos `ARRIBO_SDOS_MIN_PCT` % (100 = todas) de **sus** cuentas del SCBSDOS tienen `DMHOSTUP` del día.
- **Otro segmento el mismo día:** cada asignación espera sus propias cuentas.
- **Cuentas que ya venían en otra asignación anterior del día:** la nueva espera a que la anterior tenga sus saldos arriba (resultado `ESPERANDO SALDOS DE LA CORRIDA n`) y luego valida solo las cuentas que no venían en ella.
- **Mismo segmento dos veces** (todas las cuentas ya venían): por fecha no se puede distinguir. El arribo queda en `SALDOS POR MARCAR A MANO`, deja un aviso en la bitácora y manda un hallazgo al equipo una sola vez. Cuando confirmen que subieron ese SCBSDOS:

```sql
EXEC ops.sp_marcar_arribo <id_corrida>, 'SALDOS';   -- el arribo automático sigue con gescar, teléfonos, correos y SCBTEL
```

No cambia nada en CYBER: se usa la misma consulta a `RCVRY.delqmst` (solo se agrega la columna de `DMHOSTUP`) y no se crean ni modifican procedimientos de CYBER.

### 11. `CUENTA` con la cuenta creada y llave única en `RIESGO`

Hasta ahora la columna `CUENTA` del DAT guardaba el riesgo (era la llave) y la cuenta creada estaba solo en `CTA_BANCO`. Desde esta versión:

| Columna del DAT | TDC | Consumo e Hipotecario |
| --- | --- | --- |
| `RIESGO` | ACC_NUM — **llave única** (llave primaria) | crédito — **llave única** |
| `CUENTA` | cuenta armada (últimos 4 dígitos de PRIME+4DIG + RFC) | crédito |
| `CTA_BANCO` | cuenta armada (va a CYBER en DMSSNUM) | crédito |

- Folios, reasignadas, devoluciones, retiros, actualización de saldos, teléfonos, etiquetas y temporada cruzan por `RIESGO`. Lo que va a CYBER no cambia.
- El histórico (`dat.HISTORIA_FOLIO`), las devoluciones y los blanqueos siguen guardando el riesgo en su columna `CUENTA`.
- Al correr `05_tabla_dat_486.sql` en un servidor con la versión anterior, el cambio se hace solo y una vez: `RIESGO` = la llave de antes, `CUENTA` = `CTA_BANCO`, y la llave primaria pasa a `RIESGO`. Se imprime `DAT: la llave única pasó a RIESGO…`.
- Las corridas anteriores al cambio ya no se pueden revertir (sus respaldos traen la llave de antes): queda en el parámetro `LLAVE_RIESGO_MIGRADA`.

Hazlo sin corridas en proceso (pausa el job), corre todos los scripts de `sql/` en orden y la semilla, y revisa con el bloque B de la consulta del punto 12.

### 12. Consultas de validación (`sql/instalacion/10_validar_temporada_y_llave.sql`)

Solo lee. Córrelo completo y manda el resultado si algo no cuadra:

- **Bloque A (saldos de temporada):** parámetros, fecha de los procedimientos instalados, el paso `SALDOS TEMPORADA` de las últimas corridas, las columnas que tomó la última asignación y sus avisos, la columna base de SALDO1, los encabezados de saldo de la última base guardada, cuántas cuentas de la base maestra guardada traen las columnas de cada mes, una muestra del DAT y lo que mandó la última actualización a CYBER.
- **Bloque B (llave):** llave primaria del DAT (debe salir `RIESGO`), cuentas sin riesgo, riesgos repetidos, cuentas con `CUENTA` distinta de la cuenta creada (todas deben salir en 0) y una muestra de TDC y Consumo.

Si encendiste `SALDOS_TEMPORADA` y los saldos no cambian, el bloque A dice si faltó instalar algo, si el encabezado del banco no coincide o si la base guardada todavía no trae las columnas de mes.

### 13. La semilla conserva la temporada

Antes, `90_semilla_486.sql` borraba y volvía a cargar todos los parámetros, así que al actualizar el servidor `SALDOS_TEMPORADA` regresaba a 0. Eso pasó el 09/12: la temporada estaba encendida (la actualización 12 de las 20:22 ya la aplicó), la semilla de las 20:42 la apagó, y la actualización 14 y la asignación 19 corrieron con 0 (aviso "SALDOS_TEMPORADA = 0" en la bitácora).

Ahora la semilla guarda y repone el valor de `SALDOS_TEMPORADA`, `SALDOS_TEMPORADA_MESES`, `SALDOS_TEMPORADA_ARCHIVOS` y `SALDOS_TEMPORADA_HORA_CAMBIO`. Los demás parámetros se siguen recargando como siempre (las rutas y lo propio del servidor se reponen con `03_parametros_y_credenciales.sql`).

### 14. El DAT actualizado en TXT

Al terminar la actualización y cada asignación, en la carpeta de la corrida (`<RUTA_SALIDA>\<aaaammdd>_corrida<id>\`) queda además `DAT486_<aaaammdd>.txt`:

- El DAT completo como quedó después de la corrida (ya con altas, cambios y retiros), una cuenta por línea, ordenado por segmento y riesgo.
- Todas las columnas del DAT, separadas por `|` y con encabezado; sin comillas, para que pese menos. Importes con 2 decimales, fechas `dd/mm/aaaa`. Si un texto trae `|` o saltos de línea se cambian por espacio.
- No es para CYBER: no va en el aviso de archivos listos.
- Las líneas del DAT completo solo se guardan en la base para la última corrida de cada proceso (parámetro `SALIDAS_SOLO_ULTIMA`); el archivo de cada día sí queda en su carpeta.
- A mano, para una corrida: `EXEC ops.sp_generar_salida <id>, 'DAT_TXT_ASIG';` (o `'DAT_TXT_ACT'`) y `EXEC ops.sp_exportar_salidas <id>, @solo = 'DAT_TXT_ASIG';`.

### 15. Recordatorio para subir los saldos

Mientras el SCBSDOS de una asignación no se ve arriba en CYBER (la validación por cuenta de `DMHOSTUP` del punto 10), el arribo manda al equipo de asignaciones el correo `RECORDATORIO_SALDOS_486`:

- El primero sale `ARRIBO_RECORDATORIO_MIN` minutos (60) después del aviso de archivos listos, y luego cada 60 minutos, hasta `ARRIBO_RECORDATORIO_MAX` veces (8). `ARRIBO_RECORDATORIO_MIN = 0` lo apaga.
- Dice cuántas cuentas del SCBSDOS ya tienen los saldos del día en CYBER, cuántas faltan y la carpeta de la corrida.
- No sale si la asignación espera a otra del mismo día ni cuando los saldos se marcan a mano (para eso ya hay hallazgo).
- Lo manda el arribo: el job en cada vuelta o `ops.sp_continuar_a_mano` (punto 16). Con el job apagado y sin correr nada, no sale.

### 16. Continuar a mano con el job apagado (`sql/instalacion/11_continuar_a_mano.sql`)

`ops.sp_actualizacion_486` y `ops.sp_asignacion_486` terminan al escribir sus archivos. Lo que sigue lo hace el job en cada vuelta:

- **Actualización:** el cuadre de pagos (espera a ver en CYBER los pagos del SCBPAG; a la hora límite cierra y avisa lo que no subió) y el refresco de las vistas con los pagos.
- **Asignación:** el arribo: saldos arriba, gescar de nuevas, reasignadas y sin teléfono, depuración de teléfonos, SCBTEL, correos y correo de fin de asignación (más el recordatorio del punto 15).

Si corres las corridas a mano con el job apagado, esa parte se sigue con:

```sql
EXEC ops.sp_continuar_a_mano;                        -- hoy
EXEC ops.sp_continuar_a_mano @fecha = '2026-12-10';  -- la FECHA_PROCESO de las corridas
```

No arranca corridas nuevas ni repite lo que ya quedó OK. Córrelo cada vez que el equipo suba algo (o cada 30 minutos) hasta que la columna `SIGUE` diga `TERMINADO`. El script `11_continuar_a_mano.sql` trae además el detalle de los pasos y qué significa cada respuesta.

### 17. Job por pasos

El job **Banbaj 486 diario** pasa de un paso (`ops.sp_diario_486`) a cinco, cada 30 minutos de lunes a viernes:

| Paso | Procedimiento | Qué hace |
| --- | --- | --- |
| 1 Actualizacion | `ops.sp_paso_actualizacion` | Corre la actualización si llegaron sus archivos y no ha corrido hoy |
| 2 Cuadre de pagos | `ops.sp_paso_cuadre` | Revisa los pagos del SCBPAG en CYBER; a la hora límite cierra y avisa |
| 3 Asignacion | `ops.sp_paso_asignacion` | Corre las bases que ninguna corrida ha cargado (punto 18). Solo con la actualización de hoy OK |
| 4 Arribo | `ops.sp_paso_arribo` | Saldos, gescar, teléfonos, SCBTEL, recordatorios y fin de asignación |
| 5 Correos | `ops.sp_paso_correos` | Avisa si hay correos que no salieron (punto 20) |
| 6 Cierre | `ops.sp_paso_cierre` | Desde las 21:30, el correo de cierre del día (punto 30) |

- Si un paso termina con error, queda marcado como fallido en el historial del job, con el mensaje, y el job se bloquea (punto 22).
- Para correr un solo paso: *Start Job at Step…* en el Agente, o su procedimiento. `ops.sp_diario_486` sigue funcionando y corre los cinco en orden.
- Corre `sql/instalacion/02_crear_job_486.sql` para rehacer el job. Si el job existía, conserva si estaba encendido o apagado (ahora está apagado: enciéndelo cuando quieras que corra solo).

### 18. Bases atrasadas y segunda base del mismo segmento

- **Fecha de la base = la de su nombre.** `BASE MAESTRA_CONSUMO 09-12-2026 - SERTEC` corre con fecha 09/12 aunque se procese el 10: las cuentas quedan con la fecha en que llegó. Puede estar en la carpeta de su día o en la de hoy.
- **El paso de asignación busca bases pendientes** en la carpeta de hoy y en las de los últimos `ASIG_DIAS_ATRAS` días (5), y las corre de la más vieja a la más nueva. Una base que reemplaza a otra (la nueva trae las mismas cuentas, agregando y quitando) corre después de la vieja: así las cuentas de la vieja conservan su fecha y la nueva deja todo al día.
- **Base atrasada con una actualización más nueva:** a las cuentas existentes no se les cambian `ASIG_CAMPOS_PROTEGIDOS_ATRASADA` (`SDO_ACT,SDO_VDO,PAG_MIN,PVS,SEG`); las nuevas entran con lo de la base. Queda el aviso `ASIG BASE ATRASADA` en la bitácora y llega el hallazgo "Base maestra atrasada".
- **Segunda base del mismo segmento el mismo día:** corre como otra asignación. Antes se ignoraba.
- **La misma base no se asigna dos veces:** se reconoce por el archivo (ruta y nombre). Si la corrida falló, el job no la reintenta sola: se corrige y se corre a mano, o se revierte y el job la vuelve a tomar.
- **Varias bases del mismo segmento en una carpeta:** se toma la de fecha más reciente en el nombre. Antes se tomaba la última por orden alfabético, y con DD-MM-AAAA eso no es por fecha.
- La asignación pide una actualización OK de su día **o de uno posterior** (antes, del mismo día).
- El arribo revisa también las asignaciones de bases atrasadas que corrieron hoy.
- A mano sigue igual: `EXEC ops.sp_asignacion_486 @fecha = '2026-12-09';` revisa la carpeta del 9. Para ver qué bases tiene pendientes el job: `EXEC ops.sp_bases_pendientes;`.

### 19. Quién y cómo se ejecutó

`ops.CORRIDA` y `ops.BITACORA` tienen `ORIGEN` (`JOB` o `MANUAL`) y `USUARIO` (el login real de quien lo corrió; en las corridas ya existía, ahora con `ORIGINAL_LOGIN`). Se llenan solos en todo lo que se registra: corridas, pasos, reversas, reenvíos, marcas de arribo, retiros y etiquetado. Los pasos del job marcan su sesión como `JOB`.

```sql
SELECT TOP (50) ID_CORRIDA, FECHA, PASO, ESTATUS, ORIGEN, USUARIO, MENSAJE FROM ops.BITACORA ORDER BY ID DESC;
```

### 20. Correos que no salieron

Cada correo guarda ahora su cuerpo, perfil e importancia en `mail.ENVIO`. Si Database Mail no pudo mandarlo (error al enviarlo o quedó "failed"), el paso 5 del job manda un hallazgo una sola vez con la lista. Se reenvían a mano:

```sql
EXEC ops.sp_reenviar_correos @solo_ver = 1;                  -- cuáles no salieron hoy
EXEC ops.sp_reenviar_correos;                                -- reenvía los de hoy
EXEC ops.sp_reenviar_correos @desde = '2026-12-10 08:00';    -- desde una hora
EXEC ops.sp_reenviar_correos @id_envio = 1234;               -- uno en específico (aunque haya salido)
```

El reenvío usa el mismo asunto, cuerpo, destinatarios y adjuntos; queda ligado al original (`REENVIO_DE` / `REENVIADO_EN`) y en la bitácora de la corrida (`CORREO REENVIO`). Los correos de antes de esta versión se reenvían con el cuerpo que guardó Database Mail.

### 21. Un usuario por persona

`sql/instalacion/04_accesos_remotos.sql` trae tres renglones para el equipo de asignaciones (`<<DOMINIO\asignaciones1>>`…): pon el usuario de Windows de cada persona (o un usuario de SQL con contraseña). Van como `ADMIN` porque correr a mano la asignación o la actualización completas escribe los archivos de salida (xp_cmdshell) y reenviar correos de otros necesita ver Database Mail completo; con `OPERADOR` pueden continuar el día, marcar arribos, revisar y consultar. No compartan usuario: la bitácora guarda quién corrió cada cosa.

### 22. El job se bloquea si algo sale mal

Antes, si un paso fallaba el job seguía con el siguiente. Ahora:

- **Bloquean** (el job se detiene y en las vueltas siguientes no hace nada hasta que lo liberen):
  - la actualización con error;
  - la asignación con error, incluidas las validaciones que la detienen (layout, datos, riesgo repetido, volumen del punto 24, cuadre del punto 25);
  - los gescar: que no se generen, que no se escriban completos (punto 26) o que no se mande el aviso;
  - no poder escribir los archivos de una corrida, y el cierre del retiro (archivos, ZIP y correo de devolución).
- **Solo avisan** (llega el hallazgo y el job sigue): cuadre de pagos, teléfonos, correos, blanqueo de estatus y lo que se ejecuta en CYBER (eso lo cubre el punto 27).
- Mientras está bloqueado, los pasos 1 a 4 responden `BLOQUEADO desde … : <motivo>` y no hacen nada. El **paso 5 (correos) sigue**, para avisar si el servidor de correo se cayó.
- Al bloquearse llega el hallazgo **"Job bloqueado"** con el motivo y queda `JOB BLOQUEADO` en la bitácora.
- En el Agente, un paso que falla salta directo al paso 5.

Qué hacer:

```sql
EXEC ops.sp_job_estado;                                    -- LIBRE o BLOQUEADO, el motivo y los últimos bloqueos
-- revisar la bitácora de la corrida, corregir y, si hace falta, correr a mano lo que quedó pendiente
EXEC ops.sp_liberar_job @motivo = N'Se revisó la base de Consumo y se volvió a correr a mano';
```

Liberar pide un motivo (mínimo 10 caracteres). Quedan en `ops.JOB_BLOQUEO` quién lo liberó, cuándo y por qué, y en la bitácora el paso `JOB LIBERADO`. La siguiente vuelta del job sigue donde se quedó. Correr a mano (`ops.sp_asignacion_486`, `ops.sp_actualizacion_486`…) no está bloqueado: es la forma de corregir.

Una base que falló no la vuelve a tomar el job aunque lo liberes: se corre a mano o se revierte la corrida y entonces el job sí la toma.

Corre `sql/instalacion/02_crear_job_486.sql` para rehacer el job con este comportamiento (conserva si estaba encendido o apagado).

### 23. Archivos que todavía se están copiando

Ningún archivo de entrada se lee si se modificó hace menos de `ARCHIVO_MIN_ESTABLE` minutos (10):

- El job lo deja para la siguiente vuelta: responde `ESPERANDO: ARCHIVOS COPIANDOSE (…)` o `ESPERANDO: BASE COPIANDOSE (…)`. No bloquea.
- A mano la corrida se detiene con el error 50026 ("puede estar copiándose todavía"); se vuelve a correr en unos minutos.
- Si el servidor no deja ver la fecha del archivo (el usuario necesita `VIEW SERVER STATE`), se lee como antes.
- `0` apaga la revisión.

### 24. Base con muy pocas cuentas

Si una base maestra trae menos del `ASIG_MIN_PCT_BASE_ANTERIOR` % (50) de las cuentas que traía la base anterior del mismo segmento, la asignación se detiene (error 50027): puede venir incompleta o ser otro archivo. El mensaje dice cuántas trae, cuántas traía la anterior y en qué corrida. El job queda bloqueado.

Si la base es correcta (por ejemplo, el banco de verdad retiró muchas cuentas), se acepta en la misma ventana y se corre a mano:

```sql
EXEC sp_set_session_context N'BANBAJ_ACEPTA_VOLUMEN', N'1';
EXEC ops.sp_asignacion_486 @fecha = '2026-12-11';
EXEC ops.sp_liberar_job @motivo = N'Base de Consumo con 40% de cuentas confirmada con el banco';
```

`0` apaga la revisión.

### 25. Cuadre de conteos de cada asignación

Al terminar de generar los archivos, la asignación revisa (paso `CUADRE CORRIDA` en la bitácora):

- lo que entró de las bases = lo que pasó al layout + lo que quitaron las reglas de exclusión (los rechazos por formato ya vienen contados aparte);
- cada cuenta de las bases quedó en el DAT, en devolución o dada de baja en esa corrida;
- el `SCBSDOS` trae una línea por cuenta del DAT.

Si algo no cuadra, la asignación falla (error 50960), el DAT regresa solo a como estaba y el job se bloquea. El mensaje trae los conteos y ejemplos de cuentas.

### 26. Los archivos se vuelven a contar en disco

Después de escribir cada archivo (SCBSDOS, gescar, SCBTEL, SCBPAG, scripts de CYBER…) se cuentan sus renglones en disco y se comparan con lo generado. Si alguno no coincide (disco lleno, permisos, archivo a medias), se detiene antes del ZIP y del aviso a asignaciones, queda `ARCHIVO VERIFICADO` en ERROR con el detalle y llega el hallazgo "No se pudieron escribir los archivos"; el job se bloquea. Se vuelve a escribir con `EXEC ops.sp_exportar_salidas <corrida>;`. Si el servidor no deja leer el archivo (permiso `ADMINISTER BULK OPERATIONS`), se informa y se sigue.

### 27. Verificación de lo que se actualizó en CYBER

Después de ejecutar en CYBER los scripts de la actualización (`ACT_SALDOS`, `ACT_VENCIDO`, `ACT_PAGMIN`, `ACT_PVS_REE`) y el `RETIRO`, Banbaj baja de CYBER cómo quedaron las cuentas y lo compara con lo que mandó en cada sentencia:

| Script | Qué compara |
| --- | --- |
| `ACT_SALDOS` | `DMCURBAL` (saldo) y `dmbphone` (segmento) |
| `ACT_VENCIDO` | `dmamtdlq` |
| `ACT_PAGMIN` | `u1pagmin` |
| `ACT_PVS_REE` | `u1arcod1` (PVS) |
| `RETIRO` | `dmstatus` = `DMSTATUS_RETIRO` |

- Los importes se comparan como número (`000000001234.50` = `1234.5`).
- Si todo quedó: `CYBER VERIFICADO` OK en la bitácora.
- Si algo no quedó: `CYBER VERIFICADO` AVISO y llega el hallazgo **"Actualización en CYBER sin aplicar"** con cuántas cuentas por script, ejemplos (mandado / en CYBER) y cómo correrlo a mano: el `.sql` de la carpeta `cyber\` de la corrida o `EXEC ops.sp_cyber_ejecutar <corrida>, '<SCRIPT>';`. Después se vuelve a verificar:
  ```sql
  EXEC ops.sp_cyber_verificar <corrida>;                        -- los scripts ya ejecutados
  EXEC ops.sp_cyber_verificar <corrida>, @scripts = 'RETIRO';   -- solo uno
  ```
- Una cuenta que ya no está activa en CYBER no cuenta como falla; se informa.
- No bloquea el job: avisa. Con `CYBER_SOLO_LECTURA = 1` no se verifica (no se ejecutó nada). `CYBER_VERIFICAR = 0` lo apaga.

### 28. Historial de parámetros y de cambios a mano en el DAT

- **Parámetros:** cada cambio a `cfg.PARAMETRO` queda en `cfg.PARAMETRO_HISTORIAL` con el valor anterior, el nuevo, quién y cuándo. La semilla anota solo lo que de verdad cambió (operación `SEMILLA`).
  ```sql
  SELECT TOP (50) FECHA, CLAVE, ANTES, DESPUES, OPERACION, USUARIO FROM cfg.PARAMETRO_HISTORIAL ORDER BY ID DESC;
  ```
- **DAT:** un `UPDATE`, `INSERT` o `DELETE` escrito a mano sobre `dat.DAT_486` queda en `ops.DAT_CAMBIO_DIRECTO`: quién, desde qué programa y equipo, cuántas filas, qué columnas, hasta 50 riesgos y cómo estaban antes (JSON). Lo que hacen los procedimientos de Banbaj no se anota (ya queda en la bitácora y en el respaldo de cada corrida).
  ```sql
  SELECT TOP (20) FECHA, OPERACION, FILAS, COLUMNAS, RIESGOS, USUARIO, APLICACION, EQUIPO FROM ops.DAT_CAMBIO_DIRECTO ORDER BY ID DESC;
  ```

### 29. Conciliación DAT contra CYBER

`ops.sp_conciliar_cyber` baja de CYBER las cuentas activas del 486 y las compara con el DAT:

| Resultado | Qué significa | Qué hacer |
| --- | --- | --- |
| Activa en CYBER, no en el DAT | Se retiró en Banbaj y en CYBER sigue activa (el motivo dice cuándo y en qué corrida), o no es de Banbaj | Correr el RETIRO pendiente o revisarla |
| En el DAT, no activa en CYBER | No subió su SCBSDOS, o se retiró o dio de baja en CYBER | Subirla o retirarla del DAT |
| Por subir | Es de una asignación cuyos saldos todavía no suben | Nada: no cuenta como diferencia |

- Corre sola con el cierre del día (punto 30). A mano: `EXEC ops.sp_conciliar_cyber;`.
- Si hay diferencias llega el hallazgo "Conciliación DAT contra CYBER con diferencias" con hasta 30 cuentas. La lista completa queda en `ops.CONCILIACION` y el resumen de cada día en `ops.CONCILIACION_RESUMEN`.
- Solo avisa, no bloquea.

### 30. Correo de cierre del día

El paso **6 Cierre** del job, a partir de `CIERRE_DIARIO_HORA` (21:30), manda una vez al día el correo **"Banbaj 486: cierre del día"** al equipo de asignaciones (`CIERRE_DIARIO_486`) con:

- qué llegó y qué corrió: cada corrida con su estatus, si fue job o a mano (y quién), la hora, los archivos con sus renglones y los conteos (DAT, nuevas, reasignadas, devoluciones, rechazos; en la actualización, saldos y pagos);
- pendientes: SCBSDOS o SCBTEL sin subir, confirmación sin mandar, pagos que no subieron, scripts sin aplicar en CYBER y corridas con error;
- bloqueos del job del día, quién los liberó y por qué, o si sigue bloqueado;
- lo que se corrió a mano, por usuario;
- errores y avisos de la bitácora;
- controles: conciliación con CYBER (la corre en ese momento), cuadre de conteos, recuento de archivos, verificación en CYBER, cambios de parámetros y cambios a mano en el DAT, correos que no salieron.

Corre aunque el job esté bloqueado. A mano o para volver a mandarlo: `EXEC ops.sp_cierre_diario @forzar = 1;`. `CIERRE_DIARIO = 0` lo apaga. Queda en `ops.CIERRE_DIARIO`.

### 31. Respaldo de la base, retención y prueba de restauración

**Respaldo de la base.** Nuevo job **Banbaj 486 respaldo**, todos los días a las 23:00 (`ops.sp_respaldar_bd`):

- Respaldo completo en `RESPALDO_BD_RUTA` = `D:\Respaldos_BD_BNBJ\` (crea la carpeta si no existe), con nombre `BNABAJ_486_FULL_<aaaammdd>_<hhmm>.bak`, `CHECKSUM` y compresión (si la edición de SQL Server la tiene).
- Se verifica en el momento con `RESTORE VERIFYONLY`.
- Se guardan `RESPALDO_BD_DIAS_GUARDAR` (14) días; los `.bak` más viejos de esa carpeta se borran solos.
- Si falla (no existe la unidad D:, sin permisos, sin espacio) llega el hallazgo "Respaldo de la base con error" y el paso del job queda en error.
- La cuenta del servicio de SQL Server necesita **Modificar** en `D:\Respaldos_BD_BNBJ\`. A mano: `EXEC ops.sp_respaldar_bd;`.
- Si la ruta cambia: `UPDATE cfg.PARAMETRO SET VALOR = N'E:\Otra\' WHERE CLIENTE = '486' AND CLAVE = 'RESPALDO_BD_RUTA';` (la semilla la conserva).

**Mantenimiento semanal.** Nuevo job **Banbaj 486 mantenimiento**, los domingos a las 06:00 (`ops.sp_mantenimiento`):

- **Retención** (`ops.sp_retencion`), en lotes para no crecer el log:

  | Qué | Se guarda |
  | --- | --- |
  | Líneas de salida (`ops.SALIDA_LINEA`), scripts de CYBER y conciliación | `RETENCION_SALIDAS_DIAS` (90); los archivos ya están en la carpeta de cada corrida |
  | Bitácora y rechazos | `RETENCION_BITACORA_DIAS` (365) |
  | Cuerpo de los correos enviados | `RETENCION_CORREOS_DIAS` (180); el renglón del envío se queda |

  Nunca toca las corridas que todavía se pueden revertir (las que tienen respaldo vigente) ni nada de los últimos 30 días. No se borran las corridas, el histórico de folios ni los historiales (parámetros, layout, DAT, bloqueos). Para ver qué borraría: `EXEC ops.sp_retencion;` (con `@confirmar = 1` borra).
- **Prueba de restauración** (`ops.sp_probar_restauracion`):
  1. Arma en una tabla temporal, sin tocar el DAT, una copia del último respaldo del DAT por corrida y revisa que traiga sus renglones, que no le falten columnas, que el riesgo no venga vacío ni repetido y que el consecutivo esté guardado.
  2. Revisa que el último respaldo completo de la base no tenga más de `RESPALDO_BD_MAX_DIAS` (7) días.
  3. **Restaura de verdad** ese `.bak` en una base temporal (`BNABAJ_486_PRUEBA_RESTAURA`, con sus archivos en la misma carpeta de respaldos), la revisa con `DBCC CHECKDB`, lee el DAT y la borra. Pide espacio libre del tamaño de la base en D:. `RESPALDO_BD_PROBAR_RESTAURA = 0` lo apaga.
- Si algo falla llega el hallazgo "Mantenimiento con fallas". El historial (respaldos, retención y pruebas) queda en `ops.MANTENIMIENTO`.

Corre `sql/instalacion/02_crear_job_486.sql` para crear los jobs nuevos y el paso 6.

### 32. Archivos de salida en C:

Se probó dejar las salidas en D: y la generación de algunos archivos falló en el servidor, así que **se quedan en C:** como estaban:

| Qué | Carpeta |
| --- | --- |
| Salidas de cada corrida | `C:\Confidencial\BANBAJ\486\SALIDAS\<AAAAMMDD>_corrida<ID>\` (parámetro `RUTA_SALIDA`) |
| Modo de prueba | `C:\Confidencial\BANBAJ\486\PRUEBA\` |
| Respaldos de la base (sin cambio) | `D:\Respaldos_BD_BNBJ\` |

- La semilla trae `C:\Confidencial\BANBAJ\486\SALIDAS\`. Si ya la habías cambiado a D:, la semilla la regresa; o a mano: `UPDATE cfg.PARAMETRO SET VALOR = N'C:\Confidencial\BANBAJ\486\SALIDAS\' WHERE CLIENTE = '486' AND CLAVE = 'RUTA_SALIDA';`
- Como C: tiene poco espacio libre (unos 20 GB), el mantenimiento del domingo borra las carpetas de salida de más de `RETENCION_SALIDAS_DIAS` (90; si hace falta, bájalo a 30 o 45) y la revisión del administrador de la base avisa si la unidad de salidas queda con menos de `ESPACIO_MIN_LIBRE_GB`.
- Si las corridas de estos días dejaron carpetas en `D:\BANBAJ\486\SALIDA\`, se pueden mover a C: o borrar si ya se arribaron.

### 33. Log del DAT campo por campo

El DAT se puede seguir editando a mano (los permisos se quedan), pero todo cambio queda anotado:

| Quién cambió | Qué queda |
| --- | --- |
| **Una persona** (SSMS, la edición de la tabla, un script, SQL dinámico o un procedimiento corrido a mano) | En `ops.DAT_CAMBIO_DIRECTO`: usuario, programa, equipo, hora, lo que ejecutó y qué columnas. En `ops.DAT_CAMBIO_DETALLE`: por cada cuenta, cada campo que cambió con su valor anterior y el nuevo; en altas y bajas, el renglón completo. Hasta `DAT_LOG_MAX_FILAS` (5,000) renglones de detalle por sentencia |
| **Una corrida** (actualización, asignación, retiro, etiquetado, retroceso) | Solo el resumen con el número de corrida (el detalle ya está en la bitácora y en el respaldo de la corrida) |
| **El job** fuera de una corrida | Solo el resumen |

```sql
-- Quién cambió qué a mano
SELECT c.FECHA, c.USUARIO, c.EQUIPO, c.OPERACION, d.RIESGO, d.CAMPO, d.ANTES, d.DESPUES, c.SENTENCIA
FROM ops.DAT_CAMBIO_DIRECTO c JOIN ops.DAT_CAMBIO_DETALLE d ON d.ID_CAMBIO = c.ID
WHERE c.ORIGEN = 'MANUAL' ORDER BY c.ID DESC;
-- Historia de una cuenta
SELECT c.FECHA, c.USUARIO, d.CAMPO, d.ANTES, d.DESPUES FROM ops.DAT_CAMBIO_DETALLE d JOIN ops.DAT_CAMBIO_DIRECTO c ON c.ID = d.ID_CAMBIO
WHERE d.RIESGO = '1000000001' ORDER BY d.ID;
```

Los cambios a mano y su detalle no se borran; los resúmenes de corridas y del job se borran después de `RETENCION_BITACORA_DIAS`. El cierre del día los lista.

### 34. Administración de la base

**Espacio en D: (400 GB).** Lo comparten los respaldos, las salidas de cada corrida y la prueba de restauración. Cálculo aproximado con un respaldo de 2 GB:

| Qué | Ocupa |
| --- | --- |
| Respaldos completos (14 días × ~2 GB) | ~28 GB |
| Respaldos del log (14 días; depende de cuánto cambie el DAT al día) | ~5 a 15 GB |
| Salidas de corridas (90 días; el SCBSDOS de 100 mil cuentas pesa ~150 MB) | ~30 a 50 GB |
| Prueba de restauración del domingo (temporal: lo que ocupa la base) | lo que mida la base |

Cabe con holgura, pero se vigila: `ESPACIO_MIN_LIBRE_GB` (50) avisa cuando queda poco. Antes de cada respaldo se revisa que quepa; si no, se borran los más viejos conservando siempre los 3 más recientes (`RESPALDO_BD_MIN_COPIAS`), y si aun así no cabe, no se respalda y llega el hallazgo. La prueba de restauración no corre si no hay espacio para la base temporal. `EXEC ops.sp_revision_dba;` da los números reales.

**Ajustes de la base (una vez): `sql/instalacion/12_administracion_bd.sql`.** Córrelo primero como viene (solo muestra) y luego con `@confirmar = 1`, fuera de horario (después de las 22:00 o en fin de semana):

| Bloque | Qué hace | Por qué |
| --- | --- | --- |
| A | Modelo de recuperación **FULL** y un respaldo completo en ese momento | Con SIMPLE solo se regresa al respaldo de la noche; con FULL y el log de cada hora, a cualquier hora |
| B | Crecimiento de archivos en MB fijos (datos 512 MB, log 256 MB) | El crecimiento en % hace crecimientos cada vez más grandes y lentos |
| C | `PAGE_VERIFY CHECKSUM`, `AUTO_CLOSE OFF`, `AUTO_SHRINK OFF` | Detectar páginas dañadas y evitar cierres y reducciones que fragmentan |
| D | El Agente se reinicia solo si se detiene | Que los jobs no se queden sin correr |
| E | Compresión de página en las tablas que más crecen (copias del DAT por corrida, salidas, bitácora, rechazos, bases recibidas, histórico, log del DAT) | La base y sus respaldos ocupan menos en D: |

Con FULL es obligatorio que el job **Banbaj 486 respaldo log** esté encendido: sin respaldo del log, el log crece hasta llenar el disco (la vigilancia avisa).

**Respaldo del log.** Job **Banbaj 486 respaldo log**, cada hora a los 15 minutos (`ops.sp_respaldar_log`), en `D:\Respaldos_BD_BNBJ\LOG\`, verificado, 14 días. Con SIMPLE no hace nada.

**Restaurar a una hora.** `EXEC ops.sp_comandos_restaurar @hasta = '2026-12-11 13:40';` arma (no ejecuta) los `RESTORE` del último completo y los logs hasta esa hora, en otra base (`BNABAJ_486_RESTAURADA`) para revisar y copiar lo necesario sin tocar producción.

**Job "Banbaj 486 administrador BD"** (nuevo, todos los días a las 05:00, `ops.sp_administracion_bd`):

- **Revisión de la base** (`ops.sp_revision_dba`): modelo de recuperación y respaldos, espacio en D:, en la unidad de salidas y en las de los archivos de la base, tamaño y crecimiento de cada archivo, uso del log y sus VLF, tablas más grandes, índices fragmentados, opciones, último DBCC CHECKDB, el Agente y los jobs. Cada renglón dice OK, AVISO o FALLA y qué hacer. Lo que no está OK queda en `ops.MANTENIMIENTO`; si hay FALLA llega el hallazgo **"Administrador de la base con fallas"** con la tabla.
- **Índices y estadísticas** los domingos (`ADMIN_BD_DIA_INDICES` = 1): reorganiza (10–30 % de fragmentación) o reconstruye (más de 30 %) los índices de más de 1,000 páginas y actualiza estadísticas (`ops.sp_mantener_indices`).
- A mano: `EXEC ops.sp_revision_dba;` (solo ver) o `EXEC ops.sp_administracion_bd @indices = 1;`.

**Integridad.** El `DBCC CHECKDB` corre cada domingo sobre la copia restaurada (punto 31): revisa la base sin cargar la de producción.

### 35. Aviso si el Agente se detiene o el job deja de correr

Si el Agente de SQL Server se detiene, ningún job corre y nadie se entera. `ops.sp_vigilar_job` avisa (hallazgo "Vigilancia de Banbaj", una vez por hora y problema) si:

- el Agente no está corriendo;
- de lunes a viernes entre 07:45 y 22:00 el job diario está encendido y no ha corrido en 75 minutos (si está apagado, avisa una vez al día);
- el respaldo completo tiene más de 26 horas o el del log más de `RESPALDO_LOG_MAX_HORAS` (3).

Lo corre el paso 5 del job y, **fuera del Agente**, el Programador de tareas de Windows (Database Mail funciona sin el Agente). Instalación, una vez, en el servidor:

1. Copiar `tools/vigilar_job_486.cmd` a `C:\BANBAJ\486\` (revisar el servidor y la base al inicio del archivo).
2. Como administrador:
   ```
   schtasks /create /tn "Banbaj 486 vigilancia" /sc minute /mo 30 /tr "C:\BANBAJ\486\vigilar_job_486.cmd" /ru "DOMINIO\usuario" /rp *
   ```
   El usuario debe estar como `ADMIN` en `sql/instalacion/04_accesos_remotos.sql`. El resultado de la última vuelta queda en `C:\BANBAJ\486\vigilar_job_486.log`.

### 36. Carpeta de entrada en C:\Confidencial\BANBAJ\486\ENTRADAS

Los archivos del banco (bases maestras, saldos, pagos, etc.) ya no se leen de `Q:\CYBER\C_486\`, sino de:

```
C:\Confidencial\BANBAJ\486\ENTRADAS\<año>\<mes en español>\<día>\      ej. C:\Confidencial\BANBAJ\486\ENTRADAS\2026\diciembre\17\
```

- Se conserva la carpeta por día: así una base atrasada se deja en la carpeta del día que le corresponde y el job la toma de ahí (o se corre a mano con esa fecha).
- La semilla ya trae la ruta (`cfg.ARCHIVO.RUTA`). La cuenta del servicio de SQL Server necesita **Leer** en `C:\Confidencial\BANBAJ\486\ENTRADAS\`.
- Para cambiarla a mano sin la semilla:
  ```sql
  UPDATE cfg.ARCHIVO SET RUTA = N'C:\Confidencial\BANBAJ\486\ENTRADAS\{AAAA}\{MES}\{DD}\' WHERE CLIENTE = '486' AND RUTA LIKE N'%CYBER%C[_]486%';
  ```

### 37. Fecha de asignación en la primera asignación del mes

La regla de la primera asignación del mes de cada segmento (las cuentas que ya estaban quedan con fecha de recepción y asignación del día) solo revisaba si ya había corridas de Banbaj OK de ese segmento en el mes. Si las asignaciones anteriores del mes se hicieron antes de Banbaj, o se revirtieron o fallaron, tomaba la de hoy como la primera y le ponía la fecha del día a todo el segmento.

- **Corrección:** ahora tampoco es la primera si el DAT ya tiene cuentas de ese segmento con `FE_ASIG` del mes.
- **Regresar las fechas de la corrida de hoy de Consumo:** `sql/instalacion/13_corregir_fecha_asignacion.sql`. Pon el número de corrida (la consulta del encabezado la encuentra), córrelo para ver qué cambiaría y luego con `@confirmar = 1`. Regresa `FE_ASIG`, `FE_REC` y `FE_REG` a como estaban antes de esa corrida, tomándolas de su respaldo del DAT, y queda en el log del DAT con tu usuario. Si el SCBSDOS ya se subió a CYBER con la fecha mala (`U1ASIGDTE`), usa también `@rehacer_scbsdos = 1` y vuelve a subirlo.

### 38. Errores de CYBER en el diagnóstico

`EXEC ops.sp_diagnostico;` trae una sección **CYBER** con lo que falló o avisó en los últimos 7 días en todo lo que va a CYBER (scripts de la actualización y del retiro, arribo, teléfonos, correos, verificación y conciliación):

- un renglón por paso con cuántas veces pasó, cuándo fue la última y en qué corrida;
- en **QUE_HACER**, qué significa según el código de Oracle (columna que no existe, cuentas bloqueadas por otra sesión, valor que no cabe, PL/SQL que no compila, conexión cortada, permisos, usuario o contraseña…) y el último mensaje;
- en **ERROR_COMPLETO**, los últimos 3 mensajes completos de ese paso, con corrida, hora y usuario;
- los scripts que quedaron sin ejecutar bien, con el comando para correrlos a mano y volver a verificar.

Si no hubo errores sale un solo renglón OK. Para mandar el resultado: `sql/instalacion/07_diagnostico.sql` (o `EXEC ops.sp_diagnostico;`) y copiar las dos tablas.

### 39. Plano de los pagos que no subieron

Cuando el cuadre de pagos cierra a la hora límite (`CUADRE_PAGOS_HORA_LIMITE`) y hay pagos del SCBPAG que no aparecen en CYBER, además del correo "Pagos que no subieron a CYBER":

- se genera **`SCBPAG_FALTANTES.TXT`**, con el mismo formato del SCBPAG (104 posiciones) y solo esos pagos, en la carpeta de la corrida de la actualización (`C:\Confidencial\BANBAJ\486\SALIDAS\<fecha>_corrida<n>\`);
- el correo dice dónde está y cómo revisar otra vez después de subirlo.

Después de subirlo:

```sql
EXEC ops.sp_bajar_cyber 'PAGOS', @fecha = '2026-12-18', @solo_bajar = 1;   -- el día de la actualización
EXEC ops.sp_cuadrar_pagos <corrida>;                                        -- cuadra otra vez y reescribe el plano solo con los que sigan faltando
```

Si ya no falta ninguno, el plano queda vacío. Si el archivo no se pudo escribir (o `EXPORTAR_AUTOMATICO = 0`): `EXEC ops.sp_exportar_salidas <corrida>, @solo = N'SCBPAG_FALTANTES';`. Los pagos faltantes quedan en `ops.PAGO_FALTANTE` (y en `ops.RECHAZO`, como antes).

Los pagos repetidos en el archivo del banco se siguen arribando todos, como en el proceso anterior, con el aviso "Pagos repetidos".

### 40. Errores al ejecutar en CYBER: qué bloque falló

Los scripts a CYBER (remesa de teléfonos y correos, saldos, retiro…) se mandan en bloques de `CYBER_SENTENCIAS_POR_BLOQUE` (200) sentencias, y cada bloque hace su COMMIT. Si uno falla, la bitácora deja el paso `CYBER EJECUTA` en ERROR con:

- el script y el bloque (por ejemplo, `TEL_REMESA: falló el bloque 12 de 40`);
- qué sentencias traía y cuántas ya quedaron en CYBER;
- el error de Oracle y el inicio del bloque.

El diagnóstico lo muestra en la sección CYBER (punto 38).

En la depuración de teléfonos (modo `ACTUAL`) primero se vacía la tabla de trabajo `RCVRY.JSP_TAB_TEL_REMESA_486`, después se llena con la remesa y se revisa que cuadre con nuestro archivo; solo entonces se ejecuta el store que inactiva y activa teléfonos. Si falla al llenarla, la tabla de trabajo queda vacía o a medias, pero **el store no corre y no se toca ningún teléfono de CYBER**; la bandera 416 se apaga. Para repetir desde cero (vuelve a vaciarla y a llenarla): `EXEC ops.sp_arribar_cyber <corrida>, 'TELEFONOS';`.

### 41. SQL Server 2017

El diagnóstico del 18/12 dice que la base corre en **Microsoft SQL Server 2017 (RTM) 14.0.1000** (la versión del motor; la del Management no importa). En esa versión, `STRING_AGG` falla cuando el separador es una variable VARCHAR y el texto es NVARCHAR, y por eso fallaban **RETIRO ARCHIVOS** y **EXPORTAR AUTOMATICO** con *"Argument data type nvarchar is invalid for argument 2 of string_agg function"*. Ya quedó corregido, y desde ahora las pruebas automáticas corren en SQL Server 2017 y 2022.

Después de instalar, repetir lo que falló el 17/12:

```sql
EXEC ops.sp_exportar_salidas 32;                 -- archivos de la corrida 32 (o la que falló)
EXEC ops.sp_retiro_cerrar 31;                    -- retiro de la corrida 31: solo repite lo que no quedó OK
```

Si es posible, conviene instalar en esa instancia la última actualización acumulativa (CU) de SQL Server 2017: la RTM tiene errores corregidos después. No es obligatorio para Banbaj.

### 42. Stores de Banbaj en CYBER

El diagnóstico tenía solo **1 de 3** stores de Banbaj instalados y válidos en CYBER. Ahora el renglón *Stores de Banbaj en CYBER (existe, VALID y con EXECUTE)* dice cuál está bien y cuál no, por ejemplo:

`JSP_CORREOS_486_BANBAJ: VALID · JSP_TEL_REMESA_486_BANBAJ: no existe o el usuario de CYBER no tiene EXECUTE · JSP_TELEFONOS_DEPURA_486: VALID`

Además, el arribo revisa su store **antes de tocar CYBER**: teléfonos (`CYBER_PROC_TELEFONOS` en modo ACTUAL o `CYBER_PROC_TEL_DEPURA` en DIFERENCIA) y correos (`CYBER_PROC_CORREOS`). Si no está listo, se detiene con *"No se tocó CYBER: el store … no está listo"*: no vacía la tabla de trabajo ni prende la bandera.

Lo más probable es que el error del 17/12 en ARRIBO TELEFONOS ("Could not execute statement on remote server 'CYBER'") sea justo ese store faltante. El DBA instala el que diga el diagnóstico desde `cyber/486/oracle/` (stores nuevos; los de producción no se tocan) y da EXECUTE al usuario del servidor vinculado. Después:

```sql
EXEC ops.sp_arribar_cyber 32, 'TELEFONOS';
```

Si un store sale **INVALID**, existe pero no compila: le falta una tabla, una columna o un permiso. El diagnóstico (en *Error completo*) y el mensaje del arribo traen sus errores de compilación de Oracle (`all_errors`), por ejemplo `JSP_TEL_REMESA_486_BANBAJ linea 47, col 5: PL/SQL: ORA-00942: table or view does not exist`. Eso es lo que hay que pasarle al DBA.

Si vuelve a fallar, correrlo en SSMS: la pestaña *Mensajes* trae el error de Oracle (ORA-…), que en la bitácora no aparece porque SQL Server solo guarda el último mensaje.

### 43. SQL Server 2017 (segunda parte) y stores de teléfonos de CYBER

**RETIRO ARCHIVOS** volvió a fallar el 18/12 a las 20:27 con el mismo error de `string_agg`. La causa es otra regla de SQL Server: si el texto que se junta es VARCHAR, el separador no puede ser NVARCHAR (`N', '`). Quedaba un caso así en el exportar: la lista de archivos que no se pudieron volver a leer en disco, que es justo lo que se arma en el retiro. Se corrigieron ese caso y todos los parecidos. Además, las pruebas automáticas ahora revisan que ningún `STRING_AGG` vuelva a quedar así.

Después de instalar:

```sql
EXEC ops.sp_retiro_cerrar 31;      -- solo repite lo que no quedó OK
EXEC ops.sp_exportar_salidas 32;
```

Si el mensaje dice *"sin poder leer: …"*, el archivo sí se escribió pero no se pudo volver a contar en disco; pásame ese mensaje completo.

**Stores de teléfonos en CYBER.** El diagnóstico trajo sus errores de compilación: `ORA-00904: "SQLERRM": identificador no válido`. Es un error de nuestro script: en el bloque de errores del store, `SQLERRM` se usaba dentro de un UPDATE y de un INSERT, y Oracle no lo permite. Ya se pasa primero a una variable. El DBA vuelve a correr los dos scripts (son stores nuevos de Banbaj; los de producción no se tocan):

```
@cyber/486/oracle/JSP_TEL_REMESA_486_BANBAJ.sql
@cyber/486/oracle/JSP_TELEFONOS_DEPURA_486.sql
```

Con eso deben quedar VALID en el diagnóstico. Después: `EXEC ops.sp_arribar_cyber 32, 'TELEFONOS';`

### 44. Corrida en silencio (sin correos a Operación y AEM, sin CYBER)

Para correr una asignación o una actualización a mano sin avisar a Operación ni a AEM y sin tocar CYBER:

```sql
EXEC ops.sp_asignacion_486   @fecha = '2026-12-18', @sin_correos = 1, @sin_cyber = 1;
EXEC ops.sp_actualizacion_486 @fecha = '2026-12-18', @sin_correos = 1, @sin_cyber = 1;
```

Los dos parámetros se pueden usar juntos o por separado.

- **`@sin_correos = 1`:** no salen los correos a las listas de `CORREO_LISTAS_SILENCIO`: `OPERACION_ASIG_486` (inicio y fin de asignación, saldos en Consumo), `DEVOLUCION_OPERACION_486`, `DEVOLUCION_AEM_486` y `AEM_486`. En `mail.ENVIO` quedan con estatus `OMITIDO`. Los correos al equipo de Asignaciones (validaciones, hallazgos, archivos listos) sí salen.
- **`@sin_cyber = 1`:**
  - no se ejecuta nada en CYBER: ni PVS/REE, pagos mínimos y vencidos de la actualización, ni el retiro, ni la depuración de teléfonos o correos;
  - el arribo automático no toma esa corrida;
  - los archivos se escriben completos de una vez (no esperan al arribo de saldos ni al de teléfonos);
  - las consultas a CYBER (quejas, plan de numeración, pagos para el cuadre) sí se hacen.

La bitácora de la corrida dice qué se apagó (paso `SILENCIO`), y cada script no ejecutado queda como aviso en `CYBER EJECUTA`. El job diario no cambia: siempre corre normal.

Si después se quiere subir a CYBER lo de esa corrida:

```sql
UPDATE ops.CORRIDA SET SIN_CYBER = 0 WHERE ID_CORRIDA = <n>;
EXEC ops.sp_arribar_cyber <n>, 'TELEFONOS';      -- o 'CORREOS'; en asignación, el arribo automático la toma en su siguiente vuelta
```

### 45. Reportes a Operación: DAT, teléfonos y correos

Reemplaza a `dat486.prg`. Al terminar cada **asignación** y cada **actualización**, Banbaj manda a Operación (lista `OPERACION_ASIG_486`) el ZIP **`dat_BANJIO_<MMDDAAAA>_<HHMMSS>.zip`**, con tres archivos:

| Archivo | Columnas | Antes |
|---|---|---|
| `dat_<MMDDAAAA>_<HHMMSS>.csv` | Las 61 del DAT (mismos nombres y orden) | `dat_….xls` |
| `TELEFONOS<MMDDAAAA>_<HHMMSS>.csv` | CUENTA, STATUS, LADA, TEL, NOMBRE, FE_ALTA, FOLIO, ESTATUS, SDO_ACT, FE_SMS, FE_EMAIL | `TELEFONOS….xls` |
| `CORREO<MMDDAAAA>_<HHMMSS>.csv` | CUENTA, ESTATUS, CORREO, NOMBRE | `CORREO….xls` |

- **Formato:** CSV separado por comas, cada campo entre comillas, con encabezado. Las fechas mantienen su formato: `MM/DD/AAAA` en FE_ASIG, FEULT_GSR y FE_ULT_CR; `DD/MM/AA` en las de gestión, FE_ALTA, FE_SMS y FE_EMAIL. Los importes van con dos decimales.
- **Contraseña del ZIP:** la misma de hoy, de `agenda.dbo.contra` del 192.168.50.53 (cartera `BAJIO`, primeros 8 caracteres), por el servidor vinculado del 50.53. El usuario de `CYBER_SQL` necesita SELECT en esa tabla.
- **Datos:**
  - Lo que tiene Banbaj sale de su base: el DAT, y los teléfonos y correos de la última asignación, que llevan la remesa completa. Solo entran las cuentas que siguen en el DAT.
  - Lo que solo tiene CYBER se baja en ese momento: gestión y abandono de `RPT_DAT_486_1` (Banbaj no corre `PROC_DAT_486`; lo corre CYBER), último SMS y correo de `ACTFIL`, y la fecha de alta del teléfono de `PHONE`. Para eso hace falta SELECT en `ACTFIL` (ya está en el documento de permisos).
  - Si no se puede bajar de CYBER, los reportes salen igual, con esas columnas vacías, y la bitácora lo avisa (`REPORTES CYBER`).
- Los archivos y el ZIP quedan en la carpeta de la corrida (`C:\Confidencial\BANBAJ\486\SALIDAS\<fecha>_corrida<n>\`). Ya no se copia el DAT a `L:` ni van promesas ni IP.
- Con `@sin_correos = 1` el ZIP se genera, pero no se manda. Con `REPORTES_OPERACION = 0` no se generan.

La columna de origen de cada campo está en `cfg.SALIDA` (archivos `DAT_OPERACION`, `TEL_OPERACION` y `CORREO_OPERACION`): `d.` es el DAT de Banbaj y `r.` lo que se bajó de `RPT_DAT_486_1`. Si un campo no cuadra con el reporte anterior, se cambia su `EXPRESION` ahí, sin tocar código.

Para repetirlos a mano (por ejemplo, si falló la contraseña o el correo):

```sql
EXEC ops.sp_reportes_operacion <corrida>;                 -- genera, escribe, arma el ZIP y lo manda
EXEC ops.sp_reportes_operacion <corrida>, @enviar = 0;    -- sin correo
```

**Antes de quitar `dat486.prg`**, compara un reporte nuevo contra el último `.xls`: mismo número de cuentas y los mismos valores en algunas cuentas. Revisa sobre todo las columnas que se tomaron del DAT de Banbaj en lugar de CYBER (ETIQUETA2, ETIQUETA3, ETIQUETA4, LEYENDA, CUENTA2, ETIQUETA9 y ETIQUETA12).

### 46. Reportes a Operación: error de MS DTC

El 27/12, `EXEC ops.sp_reportes_operacion 44;` falló con *"Microsoft Distributed Transaction Coordinator (MS DTC) has stopped this transaction"*. Las bajadas de CYBER se hacían con `INSERT … EXEC (…) AT CYBER`, y eso abre una transacción que el servidor puede convertir en distribuida (MS DTC). Ahora se hacen con `OPENQUERY`, igual que la contraseña del ZIP en el 50.53: la consulta corre completa en el otro servidor y no hay transacción distribuida.

Si algo vuelve a fallar, el mensaje dice en qué paso fue: *"CYBER (último SMS y correo de ACTFIL): …"* o *"Contraseña del ZIP (agenda.dbo.contra en 192.168.50.53): …"*. Además, el correo de hallazgo ya llena su título y su tabla (antes llegaba con `{{TIPO}}`).

Después de instalar `56_sp_reportes_operacion.sql`:

```sql
EXEC ops.sp_reportes_operacion 44;
```

### 47. Reportes a Operación: validar lo que viene de CYBER

En el reporte de la corrida 44, el de teléfonos salió sin ESTATUS, FE_ALTA, FE_SMS ni FE_EMAIL, y el DAT sin TEL1-3, estatus ni fechas de gestión. Esas columnas vienen de CYBER (`RPT_DAT_486_1`, `ACTFIL` y `PHONE`), y que salgan todas vacías indica que **la bajada de CYBER falló**. Antes, en ese caso, los reportes se generaban y se mandaban igual, con esas columnas vacías, y solo quedaba un aviso en la bitácora.

**Ahora:** si la bajada de CYBER falla, si `RPT_DAT_486_1` viene vacía o si ninguna cuenta del DAT cruza con ella, los reportes **no se generan ni se mandan**. La bitácora queda con `REPORTES CYBER` en ERROR y el motivo, y llega un correo de hallazgo al equipo de Asignaciones. Cuando sale bien, la bitácora dice cuántas cuentas bajaron y cuántas cruzan con el DAT. A mano, `EXEC ops.sp_reportes_operacion <corrida>, @sin_cyber = 1;` los genera sin bajar de CYBER (con lo que haya quedado de la última bajada).

**Validación** (después de instalar `56_sp_reportes_operacion.sql`):

```sql
USE [BNABAJ_486];

-- 1. Repetir los reportes de la corrida 44 (o la última)
EXEC ops.sp_reportes_operacion 44;

-- 2. Qué pasó con la bajada de CYBER y con los reportes
SELECT FECHA, PASO, ESTATUS, MENSAJE FROM ops.BITACORA
WHERE ID_CORRIDA = 44 AND PASO IN ('REPORTES CYBER', 'REPORTES OPERACION') ORDER BY ID;

-- 3. Cuánto se bajó de CYBER
SELECT (SELECT COUNT(*) FROM stg.CYBER_RPT_DAT)    AS RPT_DAT,
       (SELECT COUNT(*) FROM stg.CYBER_ACTFIL_REP) AS ACTFIL,
       (SELECT COUNT(*) FROM stg.CYBER_PHONE_ALTA) AS PHONE;

-- 4. Cruce con el DAT: cuántas cuentas del DAT tienen gestión de CYBER
SELECT COUNT(*) AS CUENTAS_DAT, COUNT(r.CUENTA) AS CON_GESTION_CYBER
FROM dat.DAT_486 d LEFT JOIN stg.CYBER_RPT_DAT r ON r.CUENTA = d.CUENTA2 WHERE d.CLIENTE = '486';

-- 5. Muestra de cómo vienen las cuentas de los dos lados (si el cruce sale en 0)
SELECT TOP 5 '[' + CUENTA + ']' AS CUENTA_CYBER FROM stg.CYBER_RPT_DAT;
SELECT TOP 5 '[' + CUENTA2 + ']' AS CUENTA2_DAT FROM dat.DAT_486 WHERE CLIENTE = '486';
```

Cómo leerlo:

| Resultado | Qué significa | Qué hacer |
|---|---|---|
| `REPORTES CYBER` en ERROR con *"CYBER (gestión de RCVRY.RPT_DAT_486_1)"*, *"(último SMS y correo de ACTFIL)"* o *"(fecha de alta de PHONE)"* | Falló esa consulta; el error de Oracle viene en el mensaje | `ORA-00942` o `ORA-01031`: falta el permiso SELECT en esa tabla (documento de permisos). Otro error: mándamelo |
| *"RPT_DAT_486_1 de CYBER vino vacía"* | CYBER no ha corrido `PROC_DAT_486` o la tabla está vacía | Esperar a que CYBER la llene y repetir |
| *"ninguna de las N cuentas del DAT cruza…"* o paso 4 con `CON_GESTION_CYBER` en 0 | Las cuentas no vienen igual de los dos lados | Mándame el resultado del paso 5 |
| `REPORTES CYBER` en OK y `REPORTES OPERACION` en OK | Bajó bien y se mandó el ZIP | Abrir el ZIP y revisar que TEL1-3, ESTATUS y las fechas vengan llenos |

### 48. Reportes a Operación: "String or binary data would be truncated"

La validación del 28/12 (corrida 47) dio `REPORTES CYBER` en ERROR: *"CYBER (gestión de RCVRY.RPT_DAT_486_1): String or binary data would be truncated"*. Algún campo de `RPT_DAT_486_1` venía más largo que su columna en `stg.CYBER_RPT_DAT`. Por eso los conteos salieron en 0 y el cruce en 0 de 6,833. La conexión y el permiso sí funcionaron: el error es de nuestro lado.

Ahora las tres tablas de la bajada tienen todas sus columnas en `NVARCHAR(400)`, y la bajada recorta a 400 cualquier valor más largo, así que ya no puede fallar por largo. Las cuentas de la muestra (`486-101904`…) tienen el mismo formato que `CUENTA2`, así que el cruce debe salir bien.

**Regla de los reportes:** lo que tiene Banbaj sale de su DAT; de CYBER solo lo que no tenemos.

- **Del DAT de Banbaj:** TEL1, TEL2 y TEL3 (antes se tomaban de CYBER y por eso salían vacíos) y ETIQUETA5, además de todo lo que ya salía de ahí.
- **De CYBER:** la gestión de `RPT_DAT_486_1` (fechas, últimas gestiones, contadores, abandono), el último SMS y correo de `ACTFIL` y la fecha de alta de `PHONE`.
- **ESTATUS**, en el DAT y en el de teléfonos, ahora sale de `DELQMST` (`DMACRC2`) y no de `RPT_DAT_486_1`: en `DELQMST` se reflejan las actualizaciones, y `RPT_DAT_486_1` depende de cuándo corra CYBER su proceso.

Cuando CYBER cree una sola tabla con todo lo que nos falta, basta con cambiar la bajada y las expresiones de `cfg.SALIDA`.

Instalar `01_esquemas_tablas.sql` (agranda las columnas y crea `stg.CYBER_ESTATUS_REP`), `56_sp_reportes_operacion.sql` y la semilla `90_semilla_486.sql` (columnas de los reportes). Luego repetir la validación del punto 47 con la corrida 47:

```sql
EXEC ops.sp_reportes_operacion 47;
```

Ojo: el ZIP que salió el 28/12 a las 15:51 se mandó a Operación sin las columnas de CYBER. Esa corrida usaba todavía la versión anterior, que mandaba aunque fallara la bajada. Al repetirlo sale completo.

### 49. Equipo de Asignaciones en copia oculta

Todo correo que Banbaj manda a otra lista (Operación, AEM, devoluciones, reportes a Operación, saldos de Consumo…) lleva en **copia oculta (CCO)** a los destinatarios de la lista `ASIGNACIONES_486`. Si una dirección ya va en Para, CC o CCO, no se repite. Los correos que ya van a la lista de Asignaciones (validaciones, hallazgos) no cambian.

- La lista se define en el parámetro `CORREO_CCO_EQUIPO` (por omisión `ASIGNACIONES_486`); con `-` no se agrega a nadie.
- Con `CORREO_PRUEBA_PARA` (pruebas de entorno) todo sigue yendo solo a esa dirección.
- En una corrida en silencio (`@sin_correos = 1`), los correos a Operación y AEM no salen, así que tampoco llega la copia.

Para comprobarlo después del siguiente proceso:

```sql
SELECT TOP 10 FECHA, PLANTILLA, PARA, CCO, ESTATUS FROM mail.ENVIO ORDER BY ID DESC;
```

### 50. Reportes a Operación: error con "c03"

Después de instalar el punto 48, la bajada falló con un error sobre la columna `c03`. Era un error mío al agregar la consulta del estatus de `DELQMST`: quedó entre la consulta de `ACTFIL` y su uso, así que el paso de `ACTFIL` corría la consulta de `DELQMST` (2 columnas) y pedía una tercera, `c03`. Ya están en orden.

Que el error ya fuera ese indica que la bajada de la gestión de `RPT_DAT_486_1` (el primer paso) **ya funcionó** con las columnas más grandes.

Aprovechando el cambio, cada columna de las cuatro consultas va ahora con largo fijo (`cast(… as varchar2(400))`). Así el proveedor de Oracle no reporta un tamaño distinto al preparar y al ejecutar, otro error común con `OPENQUERY`.

Instalar `56_sp_reportes_operacion.sql` y repetir la validación del punto 47:

```sql
EXEC ops.sp_reportes_operacion 47;
```

### 51. De qué tabla de CYBER se bajan los datos (configurable)

Lo que los reportes a Operación bajan de CYBER (lo que no tenemos en el DAT) ya no está fijo en el código: está en la tabla **`cfg.CYBER_BAJADA`**, una fila por bajada:

| BAJADA | Tabla de CYBER hoy | Va a | Obligatoria |
|---|---|---|---|
| `GESTION` | `RPT_DAT_486_1` (fechas, últimas gestiones, contadores, abandono) | `stg.CYBER_RPT_DAT` (columnas `r.` de los reportes) | Sí |
| `ESTATUS` | `DELQMST` (`DMACRC2`) | `stg.CYBER_ESTATUS_REP` (`e.ESTATUS`) | Sí |
| `SMS_CORREO` | `ACTFIL` (último SMS y correo) | `stg.CYBER_ACTFIL_REP` (`a.FE_SMS`, `a.FE_EMAIL`) | **No** |
| `ALTA_TELEFONO` | `PHONE` (fecha de alta) | `stg.CYBER_PHONE_ALTA` (`p.FE_ALTA`) | Sí |

- **Obligatoria = Sí:** si falla, los reportes no salen y llega el hallazgo.
- **Obligatoria = No:** si falla, se avisa en la bitácora (`REPORTES CYBER` en AVISO, *"CYBER (SMS_CORREO, opcional): ORA-01031…"*) y los reportes salen con esas columnas vacías.

`SMS_CORREO` va como opcional porque hoy el usuario de CYBER no tiene permiso en `ACTFIL`. Se sigue intentando en cada corrida, así que en cuanto den el permiso empieza a llenarse solo.

**Cuando CYBER cree la tabla nueva**, basta con cambiar la consulta, sin tocar código:

```sql
SELECT BAJADA, ORDEN, DESTINO, OBLIGATORIA, ACTIVO, CONSULTA FROM cfg.CYBER_BAJADA WHERE CLIENTE = '486' ORDER BY ORDEN;

UPDATE cfg.CYBER_BAJADA SET CONSULTA = N'select cast(to_char(CUENTA) as varchar2(400)) C01, … from RCVRY.<TABLA_NUEVA>'
WHERE CLIENTE = '486' AND BAJADA = 'GESTION';
```

Reglas de la consulta (Oracle):

- Devuelve las columnas de la tabla destino **en su orden**, con alias `C01`, `C02`, …
- Cada columna como `cast(… as varchar2(400))`.
- `{CLIENTE}` se cambia por 486.
- Si una bajada ya no hace falta: `ACTIVO = 0`.

Reinstalar el script no pisa lo que se cambie en el servidor: las filas solo se crean si no existen.

**Permisos:** el documento "Permisos en CYBER Banbaj 486" ya marca como pendiente el SELECT en `ACTFIL` y trae las consultas tal como van ahora, para que CYBER genere el usuario nuevo con todos los permisos.

Instalar `01_esquemas_tablas.sql` y `56_sp_reportes_operacion.sql` y repetir la validación del punto 47 con la corrida 47 (`EXEC ops.sp_reportes_operacion 47;`). Lo esperado ahora es `REPORTES CYBER` en AVISO solo por `SMS_CORREO`, y `REPORTES OPERACION` en OK.

### 52. SEG_CICLO (TRAMO) ya no cambia en las asignaciones

Correo "ACTUALIZACION DE ETIQUETA" (29/12/2026): el crédito 1000314026 se asignó el 02/12/2026 con tramo **60-89** y el DAT ya mostraba SEG_CICLO **90+**. SEG_CICLO no debe cambiar.

**Por qué pasaba:** SEG_CICLO es el campo `TRAMO` del DAT (sale de la columna "Tramo" de la base maestra y va a CYBER en el SCBSDOS como `U1ESTRATG2`). `TRAMO` estaba en el parámetro `CAMPOS_ACTUALIZA_EXISTENTES`, así que cada asignación (cada goteo) les ponía a las cuentas que ya estaban el tramo de la base del día.

**Qué cambia:**

- `TRAMO` sale de `CAMPOS_ACTUALIZA_EXISTENTES` y no se toca en ningún otro paso, tampoco en la primera asignación del mes.
- Se queda el de la base con que entró la cuenta (alta o goteo).
- El único tramo que se actualiza es `SEG` (ETIQUETA3). Viene en los archivos de saldos de cada actualización y va a CYBER en DELQMST. Eso sigue igual.

**Instalar:** `30_sp_asignacion.sql` y la semilla `90_semilla_486.sql`.

**Regresar las cuentas que ya se cambiaron:** `sql/instalacion/14_restaurar_tramo_inicial.sql`.

- Toma el tramo del SCBSDOS de la asignación que dio de alta la cuenta (`ops.SALIDA_LINEA`, campo `U1ESTRATG2`; la corrida es `ID_CORRIDA_ALTA`).
- Solo alcanza las cuentas dadas de alta en los últimos `RETENCION_SALIDAS_DIAS` (90). Las más viejas, o las que vienen de la migración, no se tocan y se listan aparte por segmento y fecha de alta.

1. Córrelo tal cual. Muestra cuántas cuentas cambiarían, el detalle (tramo de ahora contra tramo del alta) y las que no se pueden revisar.
2. Revisa el crédito 1000314026: debe salir con `TRAMO_AHORA` 90+ y `TRAMO_ALTA` 60-89.
3. Córrelo con `@confirmar = 1` y `@rehacer_scbsdos = 1`. Corrige el DAT (queda en el log del DAT con tu usuario) y genera un SCBSDOS fuera de proceso para subir a CYBER el tramo correcto.

Para revisar una cuenta después:

```sql
SELECT RIESGO, CUENTA2, FE_ASIG, TRAMO AS SEG_CICLO, SEG AS ETIQUETA3 FROM dat.DAT_486 WHERE RIESGO = '1000314026';
```

### 53. Reporte DAT a Operación con el mapeo oficial

El reporte DAT a Operación ahora sigue el parámetro `ETIQUETADO_ALIAS`, el mismo con que Operación etiqueta. Todo sale de nuestro DAT:

| Columna del reporte | Antes | Ahora |
|---|---|---|
| SEG_CICLO | CYBER (`RPT_DAT_486_1`) | `TRAMO`, el de la base con que entró la cuenta |
| ETIQUETA3 | `TRAMO` | `SEG`, el tramo diario de los saldos |
| ETIQUETA2 | `RIESGO` | `DES_PROD` |
| ETIQUETA4 | `CTA_BANCO` | `RIESGO` (el crédito, como en el correo de Operación) |
| LEYENDA | `RFC` | `NOMBRE2` |
| CLASIFICA | CYBER | `ESTRA3` |
| ETIQUETA10 | CYBER | `ETIQUETA` |

**Instalar:** la semilla `90_semilla_486.sql`. El siguiente reporte ya sale así. Si conviene reenviarlo antes, usa `EXEC ops.sp_reportes_operacion <corrida>;` como en el punto 47.

### 54. Base de fuera para cruces (`c:\486.csv`)

Sirve para subir a SQL Server una base que se comparte por fuera (Excel o CSV) y cruzarla con el DAT.

1. Guarda el archivo como CSV en `c:\486.csv` **del servidor de SQL Server**: lo lee el servicio de SQL, no tu máquina.
   - La primera fila son los encabezados.
   - Va separado por comas; si un valor trae coma, entre comillas (Excel ya lo guarda así).
2. Corre la carga:

```sql
EXEC ops.sp_cargar_cruce_486;                                   -- c:\486.csv
-- otro archivo o separador:  @archivo = N'c:\otra.csv', @separador = N'|'
-- si el CSV es UTF-8:        @codepage = '65001'
```

3. Consulta y cruza:

```sql
SELECT * FROM dat.vw_CRUCE_486;            -- con los encabezados del archivo como columnas
SELECT x.*, d.FOLIO, d.SDO_ACT, d.TRAMO
FROM dat.vw_CRUCE_486 x JOIN dat.DAT_486 d ON d.RIESGO = x.[CREDITO];
```

Cómo funciona:

- **Cada carga reemplaza a la anterior.** Si la carga falla, se queda la base anterior.
- **La tabla:** `dat.CRUCE_486` tiene 200 columnas de texto, `C001` a `C200`. Cabe cualquier base de hasta 200 columnas.
- **La vista:** `dat.vw_CRUCE_486` se rehace en cada carga con los nombres del archivo. Un encabezado repetido queda como `NOMBRE_2`, y uno vacío queda con el nombre de su columna (`C005`).
- **Encabezados de la última carga:** `dat.CRUCE_486_COLUMNA`.
- **Historial de cargas** (archivo, filas, quién): `dat.CRUCE_486_CARGA`.
- **Todo es texto.** Para comparar importes o fechas, conviértelos en la consulta, p. ej. `TRY_CONVERT(DECIMAL(18,2), x.[SALDO])`.

**Instalar:** `58_sp_cruce.sql`.

### 55. Nuevas rutas de entrada y salida

| | Antes | Ahora |
|---|---|---|
| Entradas | `C:\Banbaj\entradas\<año>\<mes>\<día>\` | `C:\Confidencial\BANBAJ\486\ENTRADAS\<año>\<mes>\<día>\` |
| Salidas | `C:\BANBAJ\486\SALIDA\<aaaammdd>_corrida<id>\` | `C:\Confidencial\BANBAJ\486\SALIDAS\<aaaammdd>_corrida<id>\` |
| Pruebas de entorno | `C:\BANBAJ\486\PRUEBA\` | `C:\Confidencial\BANBAJ\486\PRUEBA\` |

- **Entradas:** se conserva la carpeta del día dentro de ENTRADAS, igual que antes, p. ej. `…\ENTRADAS\2026\diciembre\30\`.
- **Sin cambio:** el respaldo de la base y `c:\486.csv` (la base de cruces).

1. **Crea las carpetas.** El usuario del servicio de SQL Server (el que corre MULTISQLSERVER) necesita permisos en `C:\Confidencial`:
   - **lectura** en `ENTRADAS`;
   - **escritura** en `SALIDAS`, donde también se crean las subcarpetas de cada corrida y el ZIP con 7-Zip.
2. **Instala** la semilla `90_semilla_486.sql`. Cambia el parámetro `RUTA_SALIDA` y la ruta de todos los archivos de entrada (`cfg.ARCHIVO.RUTA`), también los que el equipo hubiera editado con la ruta vieja.
3. **Instala** también `52_sp_exportar.sql`, `64_sp_cierre_y_mantenimiento.sql`, `66_sp_dba.sql`, `76_sp_arribo_cyber.sql`, `78_sp_automatico.sql` y `85_sp_pruebas_entorno.sql`. Solo cambia la ruta que usan si falta el parámetro.
4. **Mueve** lo que haya pendiente en `C:\Banbaj\entradas\` a la carpeta nueva.

Verificar:

```sql
SELECT CLAVE, VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE = 'RUTA_SALIDA';
SELECT DISTINCT RUTA FROM cfg.ARCHIVO WHERE CLIENTE = '486';          -- solo C:\Confidencial\BANBAJ\486\ENTRADAS\{AAAA}\{MES}\{DD}\
EXEC master.dbo.xp_fileexist N'C:\Confidencial\BANBAJ\486\SALIDAS\';  -- File is a Directory = 1
EXEC master.dbo.xp_fileexist N'C:\Confidencial\BANBAJ\486\ENTRADAS\';
EXEC ops.sp_diagnostico;   -- carpetas y archivos del día
```

### 56. Gescar de teléfono erróneo (solo los nuevos)

En la asignación, los teléfonos del DAT que no suben a CYBER ahora quedan registrados. Hay tres causas:

- **FORMATO:** menos de 10 dígitos, con letras, empieza con 0, o es un número basura de `TEL_INVALIDOS`.
- **SIN PLAN DE NUMERACION:** no está en el plan de numeración.
- **LADA NO VALIDA:** CYBER no admite esa lada (`cfg.PHNVAL`).

Por cada teléfono erróneo **nuevo** sale un renglón en el gescar `SCBACTH_TELERR.TXT`, con el comentario `TELEFONO ERRONEO NO SUBE AL SISTEMA (1234)` (los últimos 4 dígitos del teléfono).

- **Qué cuenta como nuevo:** una combinación de cuenta y teléfono que no se había visto antes, guardada en `ops.TELEFONO_ERRONEO`. Si el mismo teléfono sigue mal en la siguiente asignación, ya no se repite.
- **Primera vez:** la primera asignación después de instalar solo registra los erróneos que ya había, sin gescar. Queda un AVISO `TELEFONOS ERRONEOS` en la bitácora. Desde la siguiente asignación salen solo los nuevos.
- **Cuándo se escribe:** igual que los gescar de nuevas, reasignadas y sin teléfono, cuando suben los saldos, porque la cuenta tiene que existir en CYBER. Sin arribo automático, sale con los demás archivos de la asignación.
- **Si no aparece el plano:** con `ARRIBO_AUTOMATICO = 1`, la asignación lo deja pendiente. En la bitácora, el paso `EXPORTAR AUTOMATICO` dice "esperan su paso del arribo: …GESCAR_TEL_ERRONEO". Lo escribe el job de arribo al subir los saldos (paso `ARRIBO SALDOS`). A mano, ya con los saldos arriba: `EXEC ops.sp_arribo_gescar_sintel <corrida>;`. Ese comando escribe el de sin teléfono y el de teléfonos erróneos, y deja el paso `GESCAR TEL ERRONEO` en la bitácora.
- **Si se deshace una corrida:** sus erróneos vuelven a contar como nuevos.
- **Para apagarlo:** parámetro `GESCAR_TEL_ERRONEO = 0`.

**Instalar:** `01_esquemas_tablas.sql`, `10_funciones.sql`, `35_sp_respaldo.sql`, `45_sp_telefonos.sql`, `76_sp_arribo_cyber.sql`, `78_sp_automatico.sql` y la semilla `90_semilla_486.sql`.

Para revisar:

```sql
SELECT CUENTA2, TELEFONO, CAMPO_DAT, MOTIVO, ID_CORRIDA, GESCAR, FE_ALTA FROM ops.TELEFONO_ERRONEO ORDER BY ID DESC;
SELECT LINEA FROM ops.SALIDA_LINEA WHERE ARCHIVO = 'GESCAR_TEL_ERRONEO' AND ID_CORRIDA = <corrida>;
```

### 57. El SCBTEL igual que el de Fox

Comparación del 30/12 entre el SCBTEL de Fox (15,273 renglones) y el nuestro (14,961):

- **La única diferencia real:** 312 teléfonos que no están en el plan de numeración. Esa serie tampoco está en el plan de Fox (PNC.DBF), pero Fox los manda como **fijos con lada 01** (p. ej. 8788340058 → `01878` + `8340058`) y CYBER los acepta. Nosotros los descartábamos (`TEL_EXIGIR_PNM = 1`, regla de G4_025_TELEFONOS).
- **El resto:** coincide. Nosotros no mandamos nada que Fox no mande.
- **398 renglones más:** son el mismo teléfono en cuentas nuevas con distinto folio en Fox y en SQL. Es otro tema: el orden en que se asignan los folios a las cuentas nuevas.

**Qué cambia:**

- `TEL_EXIGIR_PNM` queda en **0**. Lo que no está en el plan sale como fijo, con el mismo formato que Fox: tipo 1/2/4 según el campo, `01` + lada, y el resto del número. Sigue pasando por la validación de ladas de CYBER (`cfg.PHNVAL`).
- **Gescar de teléfono erróneo:** esos teléfonos ya no van ahí. Quedan los de formato malo y los de lada que CYBER no admite.
- **Vacíos y ceros:** los valores vacíos o que solo traen ceros ("0", "0000000000") ya no cuentan como teléfono erróneo, porque la base no trae teléfono ahí.

**Instalar:** `45_sp_telefonos.sql` y la semilla `90_semilla_486.sql`.

Para comparar en la siguiente asignación (debe dar 0 en "solo Fox" con las mismas cuentas):

```sql
SELECT COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = <corrida>;
SELECT PASO, MENSAJE FROM ops.BITACORA WHERE ID_CORRIDA = <corrida> AND PASO = 'TELEFONOS';  -- "sin plan de numeración: 0"
```

### 58. Folios igual que Fox

**Por qué no coincidían:**

- **Fox (`paso.prg`):** arma LAYOUT1 con la base TDC, luego CONSUMO y luego HIPOTECARIO, cada una en el orden de los renglones del archivo. Después recorre LAYOUT1 en ese orden y da los folios consecutivos desde el último de tab7.
- **Nosotros:** los dábamos por segmento y riesgo.

Lo comprobé con la asignación del 30/12: los 17 folios nuevos de Fox (181645 a 181661) van exactamente en el orden de la base CONSUMO de ese día.

**Qué cambia:** las cuentas nuevas toman folio en el mismo orden que en Fox: TDC, CONSUMO, HIPOTECARIO (`cfg.ARCHIVO.ORDEN`) y el renglón del archivo. Las reasignadas siguen igual: reutilizan el último folio que tuvo el crédito, como Fox con el DAT y con PURGA. `prog15.prg` ordena PURGA por `FE_REC` descendente para tomar el más reciente.

Para que los folios de cada día sean iguales en los dos sistemas, hacen falta tres cosas:

1. Las mismas bases del día (los mismos archivos, sin reordenar).
2. El mismo consecutivo de arranque (`dat.FOLIO_CONSECUTIVO` = último folio de tab7).
3. Las mismas cuentas en el DAT y en la historia: las que ya quedaron distintas se corrigen con el script de abajo.

**Instalar:** `30_sp_asignacion.sql`.

Si al instalar sale `Invalid column name 'ORDEN_ORIGEN'` (en `sp_asig_alta`), es la versión anterior del script: el layout de la última corrida no tenía esa columna. Baja `30_sp_asignacion.sql` otra vez de main; ya la agrega antes de compilar.

**Alinear las cuentas que ya quedaron con otro folio:** `sql/instalacion/15_alinear_folios_fox.sql`.

1. En Fox, saca el DAT con riesgo y folio a `c:\486.csv` del servidor de SQL:
   ```
   USE O:\DAT\GPO1\486\DAT
   COPY TO C:\486.csv FIELDS RIESGO, FOLIO TYPE CSV
   ```
   Anota el último folio de `O:\DAT\GPO1\486\tab7`.
2. Corre el script tal cual. Carga el archivo en la tabla de cruces y muestra:
   - cuántas cuentas tienen otro folio y cuáles son (`CUENTA2_SQL` contra `CUENTA2_FOX`);
   - las cuentas que están solo en un DAT;
   - los choques: el folio de Fox lo tiene otra cuenta nuestra;
   - el consecutivo de cada sistema.
3. Corre con `@confirmar = 1` y `@tab7 = <último folio de tab7>`. Cambia FOLIO y CUENTA2 en el DAT, en la historia de folios (renglón activo) y en los teléfonos erróneos, y deja el consecutivo igual que tab7.
4. Hazlo **antes de la siguiente asignación** en SQL Server.

Si alguna de esas cuentas ya se mandó a CYBER con el folio de SQL Server, CYBER debe quedarse con el de Fox. Revísalo antes de subir nada de esas cuentas.

### Verificación de estos cambios

```sql
USE [BNABAJ_486];
EXEC ops.sp_diagnostico;   -- sin FALLA en Carpetas, ZIP y Conexiones; renglones de la primera asignación del mes por base
SELECT CLAVE, VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486'
  AND CLAVE IN ('RUTA_SALIDA', 'ASIG_FECHAS_INICIO_MES', 'RUTA_MIS', 'CARPETA_ZIP', 'RUTA_DEVOLUCION_CYBER');
  -- deben salir solo RUTA_SALIDA y ASIG_FECHAS_INICIO_MES
SELECT SISTEMA FROM cfg.CREDENCIAL WHERE SISTEMA IN ('CYBER_SQL', 'PNM_SQL');   -- las dos, si las capturaste
SELECT COL_LENGTH('stg.CYBER_DELQMST_ACT', 'HOSTUP') AS HOSTUP;               -- no NULL (punto 10)
-- Puntos 11 y 12: correr sql/instalacion/10_validar_temporada_y_llave.sql (bloque B: llave primaria RIESGO y revisiones en 0)
EXEC ops.sp_job_estado;                                                        -- punto 22: LIBRE
EXEC ops.sp_revision_dba;                                                      -- punto 34: sin FALLA (después de 12_administracion_bd.sql y del primer respaldo)
EXEC ops.sp_vigilar_job;                                                       -- punto 35: TODO CORRE
SELECT CLAVE, VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE IN ('RUTA_SALIDA', 'RESPALDO_BD_RUTA');   -- las dos en D:
EXEC ops.sp_retencion;                                                         -- punto 31: qué borraría (no borra)
EXEC ops.sp_probar_restauracion;                                               -- punto 31: restauración del DAT, respaldo de la base y restauración en base temporal OK
EXEC ops.sp_cierre_diario @forzar = 1;                                         -- punto 30: llega el correo de cierre (con la conciliación del punto 29)
SELECT CLAVE, VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486'
  AND CLAVE IN ('ARCHIVO_MIN_ESTABLE', 'ASIG_MIN_PCT_BASE_ANTERIOR', 'CYBER_VERIFICAR');   -- 10, 50 y 1
SELECT OBJECT_ID('cfg.tr_PARAMETRO_HISTORIAL') AS TRIG_PARAM, OBJECT_ID('dat.tr_DAT_486_CAMBIO_DIRECTO') AS TRIG_DAT;  -- los dos no NULL
```

Después de la siguiente corrida, revisa que en `C:\Confidencial\BANBAJ\486\SALIDAS\<AAAAMMDD>_corrida<ID>\` estén los archivos, la carpeta `cyber\` y, si hubo retiro, el ZIP; y que no aparezca nada nuevo en `Q:` ni en `Cyber_00`.

## Lo que hace la versión actual

- **Etiqueta 6 (REE).** El etiquetado sale de la base maestra: TDC `ENFOQUE_PLAN DE PAGOS`, Consumo `ENFOQUE_REESTRUCTURA`. Hipotecario todavía no tiene regla. El REE se quita en dos casos:
  - **Por la base:** la cuenta llega en la base maestra sin la leyenda y ya estaba etiquetada. Se blanquea al actualizar las existentes, queda el registro como `BASE` y la etiqueta vacía sube a CYBER en el SCBSDOS.
  - **Por tramo:** el tramo que manda el banco en el archivo de saldos (`SEG` del DAT, que en el DAT de Operación es `ETIQUETA3`) no es elegible. En TDC solo son elegibles `VEN2` y `VEN3` (`VEN4` y `CCAS` pierden el REE). En Consumo, de `1-29` a `90+` (`CASTIGADA` lo pierde). Corre en la actualización (el blanqueo sube a CYBER en `ACT_PVS_REE` como `u1ext2 = ''`) y en la asignación (va en el SCBSDOS). Una cuenta sin tramo, por ejemplo una nueva que todavía no trae saldos, no se toca.
  - Los tramos elegibles están en los catálogos `ETIQUETA6_SEG_TDC` y `ETIQUETA6_SEG_CONSUMO` (`SI` conserva, `NO` blanquea). Un tramo que no está en el catálogo también blanquea, y queda un AVISO en la bitácora con el valor y cuántas cuentas lo traen. Si el banco manda un tramo nuevo que sí es elegible:

```sql
USE [BNABAJ_486];
EXEC cfg.sp_catalogo_alta @catalogo = 'ETIQUETA6_SEG_TDC', @origen = N'VEN1', @destino = N'SI';
SELECT * FROM ops.ETIQUETA6_BLANQUEO WHERE ID_CORRIDA = <corrida>;          -- qué se blanqueó (TIPO = BASE o TRAMO)
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'ETIQUETA6_BLANQUEO';   -- solo si hay que apagarlo
```

- **ETIQUETA6 en el DAT.** La etiqueta vive en `dat.DAT_486.ETIQUETA6`; `ops.ETIQUETA6_BLANQUEO` registra solo a quién se le quitó y por qué. También sale en la tabla de AEM (`aem.DAT_486`, columna `ETIQUETA06`) y en el CSV del DAT para MIS (`DAT486_<aaaammdd>.csv`, última columna `ETIQUETA6`).
- **Correos** con el formato del equipo (`Documento1.txt` de Banbaj_banc), con la firma del buzón del 486 (`asig.486.cdmx@sertec.com.mx`) y los colores de BanBajío: encabezado morado `#a54686` y acento rojo `#ed1c24`, con los grises del formato de ejemplo. Los correos de alerta (importancia alta) llevan una franja roja y el ícono "!". Las tablas de los correos usan los mismos colores. La semilla reemplaza el cuerpo de las plantillas y la firma; el asunto, la lista y la importancia que hayas cambiado se respetan.
- **Pruebas de entorno.** Con el modo de prueba encendido, cada actualización o asignación queda anotada en `ops.PRUEBA_CORRIDA` desde que empieza. Así el paso 7 de `pruebas_entorno/` la revierte aunque el paso 6 se corte a la mitad. El paso 7 también lista las corridas que arrancaron con el modo encendido aunque no estén anotadas, y acepta `@anotar_corrida` para agregar una a mano.
- **La semilla conserva** `LLAVE_RIESGO_MIGRADA`, `MIGRACION_LIMPIA` y `PRUEBAS_LIMPIAS`.
- **Llave única por riesgo.** La llave del DAT es la columna `RIESGO` y la del histórico el riesgo, en todos los segmentos (en TDC, el ACC_NUM). La columna `CUENTA` del DAT muestra la cuenta creada (en TDC la armada), que también está en `CTA_BANCO` y sigue yendo a CYBER (DMSSNUM, SCBPAG, etiquetas). Consumo e Hipotecario devuelven por riesgo.
- **Validación de la entrada.** Antes de tocar el DAT se revisa el layout y los datos de cada archivo: importes, teléfonos, correos, catálogos, cuentas repetidas, riesgo repetido o con letras, archivo idéntico al de un día anterior, saldos que no cruzan con el DAT y volumen. Si algo no pasa, la corrida se detiene (CANCELADA) y llega `VALIDACION_ENTRADA_486`. Avisos sin parar: riesgo con otro RFC, cambio de segmento y pagos repetidos.
- **Una asignación por segmento.** Si el otro segmento llega más tarde, el job corre otra asignación solo con él; el arribo sigue cada asignación del día.
- **Proceso autónomo.** El job corre actualización y asignación, escribe los archivos, avisa al equipo de asignaciones y corre solo las depuraciones en CYBER cuando detecta que subieron los planos. A mano queda subir los planos de ancho fijo.
- **Teléfonos.** Con `TEL_DEPURACION = ACTUAL` la remesa completa va a CYBER. Con `DIFERENCIA`, Banbaj compara una foto de `PHONE` con nuestro archivo y a CYBER solo sube lo que cambia. Solo van los teléfonos cuya lada y longitud están en `cfg.PHNVAL`, la copia de PHNVAL de CYBER que se renueva sola el día 1 de cada mes.
- **Salidas solo en la carpeta de la corrida (dic-2026).** Todo lo que genera Banbaj queda en `C:\Confidencial\BANBAJ\486\SALIDAS\<aaaammdd>_corrida<id>\`, incluido el ZIP de retiros. Ya no se escribe en `Q:` (el DAT para MIS `DAT486_<fecha>.csv` ya no se genera) ni en `\\192.168.50.1\Cyber_00` (ya no se genera `MX_G1MCT_DVBJIG_*`: AEM toma los retiros del día de `aem.RETIROS_HOY`). Los scripts de CYBER siguen igual. Al actualizar desde una versión anterior, corre una vez `sql/instalacion/08_limpiar_salidas_retiradas.sql` (paso 2).
- **Usuarios AEM y MIS.** Consultan directo su esquema en SQL Server, cada uno con su login. No reciben archivos.

## Rutas de entrada y salida

Las rutas `C:\` y `D:\` son del **servidor de SQL Server**, no de la PC de quien ejecuta. La cuenta del servicio de SQL Server debe poder leer las de entrada y escribir en las de salida.

| Qué | Ruta | Parámetro o dónde se cambia |
|---|---|---|
| **Entrada.** Bases maestras y archivos de actualización del banco | `C:\Confidencial\BANBAJ\486\ENTRADAS\<año>\<mes>\<día>\` (ej. `C:\Confidencial\BANBAJ\486\ENTRADAS\2026\noviembre\26\`). Mes en español y minúsculas, día con dos dígitos. Asignación: `BASE MAESTRA_TARJETA*.csv`, `BASE MAESTRA_CONSUMO*.csv`, `BASE MAESTRA_HIPOTECARIO*.csv`. Actualización: `SERTEC_Saldos_tdc*.txt`, `SERTEC_Saldos_Cons*.txt`, `SERTEC_Saldos_Hip*.txt` (apagado), `SERTEC_Pagos*.txt` | `cfg.ARCHIVO.RUTA` y `PATRON_NOMBRE` |
| **Entrada.** Tablas de CYBER (DELQMST, PHONE, PHONE_G1, ADDRESS, UDA1, RPT_DAT_486_1, PHNVAL, remesas, bitácora de banderas) | Servidor vinculado `[CYBER]` (Oracle), no es carpeta | `CYBER_LINKED_SERVER`, `cfg.sp_cyber_conectar` |
| **Entrada.** CSV de la migración desde FoxPro (una sola vez) | `C:\MIGRA486\<FUENTE>.csv` en el servidor de SQL Server | `@carpeta` de `ops.sp_migrar_486` |
| **Entrada.** CSV de exclusiones y etiquetas (cargas a mano) | La que indiques, visible para el servicio de SQL Server (ej. `C:\BANBAJ\486\CARGAS\`) | `@archivo` de `cfg.sp_exclusion_cargar` y `cfg.sp_etiqueta_cargar` |
| **Salida.** Archivos planos de cada corrida | `C:\Confidencial\BANBAJ\486\SALIDAS\<aaaammdd>_corrida<id>\` (ej. `C:\Confidencial\BANBAJ\486\SALIDAS\20261126_corrida125\`) | `RUTA_SALIDA` |
| **Salida.** Scripts de Oracle de esa corrida (ACT_SALDOS, ACT_PVS_REE, retiro, depuraciones) | `C:\Confidencial\BANBAJ\486\SALIDAS\<aaaammdd>_corrida<id>\cyber\` | `RUTA_SALIDA` |
| **Salida.** ZIP de retiros con contraseña | `C:\Confidencial\BANBAJ\486\SALIDAS\<aaaammdd>_corrida<id>\RETIROS_PAG_486_<mmddaaaahhmmss>.zip` (en la carpeta de la corrida) | `RUTA_SALIDA` (contraseña: credencial `ZIP_RETIROS`) |
| Programa para el ZIP | `C:\Program Files\7-Zip\7z.exe` | `RUTA_7ZIP` |
| Carpeta de las pruebas de entorno | `C:\Confidencial\BANBAJ\486\PRUEBA\` (se borra al terminar) | `@carpeta` de `ops.sp_prueba_modo` |
| Respaldo de la base antes de actualizar | `C:\BANBAJ\respaldo_BNABAJ_486_<aaaammdd>.bak` | Comando `BACKUP` del paso 0 |

Archivos que deja cada proceso en la carpeta de su corrida:

| Proceso | Archivos |
|---|---|
| Asignación | `SCBSDOS.TXT`, `SCBTEL.TXT`, `sub_mst.TXT`, `sub_mail.TXT`, `SCBACTH_486NU.TXT`, `SCBACTH_486REA.TXT`, `SCBACTH_SINTEL.TXT` (al subir los saldos) |
| Actualización | `SCBPAG.TXT` y en `cyber\` los scripts `ACT_SALDOS`, `ACT_VENCIDO`, `ACT_PAGMIN` y `ACT_PVS_REE` (este último lleva también el blanqueo de ETIQUETA6) |
| Retiro | `SCBACTH_486.TXT`, `RETIROS_486_<aaaammdd>.csv` y el ZIP `RETIROS_PAG_486_<mmddaaaahhmmss>.zip` |
| Etiquetado | `SCBSDOS.TXT` |
| Blanqueo de status | `BLANQUEA_486_<aaaammdd>.csv` |

Para ver las rutas que tiene el servidor:

```sql
USE [BNABAJ_486];
SELECT CODIGO, PROCESO, RUTA, PATRON_NOMBRE, ACTIVO FROM cfg.ARCHIVO WHERE CLIENTE = '486' ORDER BY PROCESO, ORDEN;
SELECT CLAVE, VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486'
  AND CLAVE IN ('RUTA_SALIDA', 'RUTA_7ZIP', 'CYBER_LINKED_SERVER');
```

## Revisión pendiente: teléfonos de CYBER

Con esta versión, las quejas se leen sin el error de intercalación (`Cannot resolve the collation conflict … in the UNION operation`) y el plan de numeración sale de su propio vínculo a la 50.51. Después de actualizar, corre esto y manda el resultado:

```sql
USE [BNABAJ_486];

/* 1. Volver a crear los vínculos (50.53 quejas y 50.51 plan) y leer quejas y plan; los mensajes salen en pantalla */
EXEC cfg.sp_telbaj_conectar;
EXEC ops.sp_telefonos_refrescar_cyber;      -- debe decir OK en quejas y en plan, sin AVISO

/* 2. Lo que quedó cargado */
SELECT COUNT(*) AS QUEJAS FROM cfg.TEL_QUEJA_CYBER;
SELECT COUNT(*) AS RANGOS, SUM(IIF(TIPORED = 'MOVIL', 1, 0)) AS MOVILES FROM cfg.PLAN_NUMERACION;

/* 3. Tabla y columnas del plan en la 50.51 (para confirmar PNM_TABLA) */
SELECT CLAVE, VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE IN ('PNM_LINKED_SERVER', 'PNM_TABLA', 'TELBAJ_LINKED_SERVER', 'TELBAJ_TABLAS');
SELECT TOP 5 * FROM OPENQUERY([192.168.50.51], 'select top 5 * from CYBER.dbo.CAT_PNM');   -- cambia el nombre si la tabla se llama distinto (por ejemplo PNC)

/* 4. Intercalación de cada tabla de quejas en la 50.53 */
SELECT * FROM OPENQUERY([192.168.50.53], 'select ''telbaj'' as tabla, collation_name from cyber.sys.columns where object_id = object_id(''cyber.dbo.telbaj'') and name = ''cuenta''
                                           union all select ''telbaj1'', collation_name from cyber.sys.columns where object_id = object_id(''cyber.dbo.telbaj1'') and name = ''cuenta''
                                           union all select ''TENOVA1'', collation_name from tenova.sys.columns where object_id = object_id(''tenova.dbo.TENOVA1'') and name = ''cuenta''');

/* 5. Revisión general */
EXEC ops.sp_diagnostico @escribir = 0;      -- bloque Conexiones: quejas y plan en OK
```

Si el paso 1 sigue con aviso, manda el mensaje completo.

## Pasos

### 0. Antes de empezar

1. Baja la última versión de `main` del repositorio (o descarga el ZIP).
2. Apaga el job y respalda la base:

```sql
EXEC msdb.dbo.sp_update_job @job_name = N'Banbaj 486 diario', @enabled = 0;   -- si ya lo creaste
BACKUP DATABASE [BNABAJ_486] TO DISK = N'C:\BANBAJ\respaldo_BNABAJ_486_<aaaammdd>.bak' WITH COPY_ONLY, INIT;
```

### 1. Guardar los parámetros que ya ajustaste

La semilla (`90_semilla_486.sql`) borra y vuelve a escribir los parámetros, los archivos de entrada y las plantillas del 486. Guarda los valores actuales para reponer los tuyos:

```sql
USE [BNABAJ_486];
IF OBJECT_ID('dbo.PARAMETRO_ANTES') IS NOT NULL DROP TABLE dbo.PARAMETRO_ANTES;
SELECT CLAVE, VALOR INTO dbo.PARAMETRO_ANTES FROM cfg.PARAMETRO WHERE CLIENTE = '486';
```

Las credenciales (Oracle y ZIP) no se borran: viven cifradas en otra tabla.

### 2. Correr todos los scripts de `sql/` en orden

En SSMS abre y ejecuta uno por uno (cada uno empieza con `USE [BNABAJ_486];`), en orden de nombre, todos los `.sql` de la carpeta `sql/` (de `01_esquemas_tablas.sql` a `90_semilla_486.sql`). No los de `sql/instalacion/`. Los archivos están en UTF-8: si al abrir uno en SSMS los acentos se ven raros (por ejemplo `Ã©`), ciérralo sin guardar y usa el comando de PowerShell de abajo, que los lee bien.

O, desde PowerShell en la carpeta del repositorio (se detiene en el primer error):

```powershell
Get-ChildItem .\sql\*.sql | Sort-Object Name | ForEach-Object {
    Write-Host $_.Name
    sqlcmd -S "STCSVASIGNAC044\MULTISQLSERVER" -d BNABAJ_486 -E -b -I -f 65001 -i $_.FullName
    if ($LASTEXITCODE -ne 0) { throw "Falló $($_.Name)" }
}
```

Si un script marca error, el ciclo se detiene ahí y los siguientes no se instalan: corrige y vuelve a correr el ciclo completo (todos se pueden repetir). Si sale `Msg 3729 … fn_texto … referenced by object 'fn_fecha'`, tienes una copia vieja de `10_funciones.sql`: baja otra vez `main`.

Al terminar, comprueba:

```sql
USE [BNABAJ_486];
SELECT COUNT(*) AS PROCEDIMIENTOS FROM sys.procedures;                                       -- al menos 74
SELECT VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE = 'CYBER_HOSTUP_EXPR';       -- to_char(DMHOSTUP, 'YYYYMMDD')
SELECT CASE WHEN OBJECT_DEFINITION(OBJECT_ID('ops.sp_arribo_bajar')) LIKE '%CYBER_HOSTUP%' THEN 'nuevo' ELSE 'VIEJO' END AS SP_ARRIBO_BAJAR;
```

**Si vienes de una versión anterior a dic-2026:** corre `sql/instalacion/08_limpiar_salidas_retiradas.sql`, primero con `@confirmar = 0` (muestra lo que borraría) y luego con `@confirmar = 1`. Borra los parámetros `RUTA_MIS`, `CARPETA_ZIP` y `RUTA_DEVOLUCION_CYBER`, las salidas `DAT_MIS_*` y `DEVOL_CYBER` con sus líneas de corridas pasadas, y la vista `ops.v_DAT_486_MIS`. Con `@borrar_zips_c = 1` también borra los ZIP viejos `C:\RETIROS_PAG_486_*.zip` (si no, bórralos a mano: traen datos de clientes). No toca el DAT, la bitácora ni la carpeta de MIS en `Q:`. Si ya no hay nada que borrar, no hace nada.

### 3. Reponer tus parámetros

Revisa qué valores tuyos cambió la semilla:

```sql
USE [BNABAJ_486];
SELECT a.CLAVE, a.VALOR AS TUYO, p.VALOR AS NUEVO
FROM dbo.PARAMETRO_ANTES a
JOIN cfg.PARAMETRO p ON p.CLIENTE = '486' AND p.CLAVE = a.CLAVE
WHERE ISNULL(a.VALOR, N'') <> ISNULL(p.VALOR, N'')
ORDER BY a.CLAVE;
```

- Repón siempre `CYBER_ORACLE_ORIGEN`, con puerto y servicio: `192.168.90.10:1521/NOMBRE_SERVICIO` (sale del `tnsnames.ora` de la PC donde corre sqlldr, o te lo da el DBA con `lsnrctl status`).
- Repón también cualquier otro parámetro que hayas ajustado a mano, como rutas o tu correo de prueba.
- `RUTA_MIS`, `CARPETA_ZIP` y `RUTA_DEVOLUCION_CYBER` ya no existen (la semilla no los crea): no los vuelvas a insertar. El ZIP queda en la carpeta de la corrida, dentro de `RUTA_SALIDA`.
- **No** repongas `CYBER_PROC_CORREOS` ni `CYBER_PROC_TELEFONOS`: ahora apuntan a los stores nuevos de Banbaj (`RCVRY.JSP_CORREOS_486_BANBAJ`, `RCVRY.JSP_TEL_REMESA_486_BANBAJ`); los de producción no se tocan.
- **No** repongas `ARRIBO_AUTOMATICO`, `ACT_CYBER_AUTOMATICO`, `RETIRO_CYBER_AUTOMATICO`, `BLANQUEO_AUTOMATICO` ni `CONFIRMACION_AUTOMATICA`: sus valores de la semilla (1, 1, 1, 1 y 1) son el proceso autónomo.
- `VALIDAR_LAYOUT` y `VALIDAR_DATOS` vienen en 1. No escriben en CYBER, solo detienen y avisan al equipo de asignaciones, así que conviene dejarlos prendidos también durante el paralelo.
- Lo que cambies en `cfg.ARCHIVO` (carpeta, nombre), en `cfg.ARCHIVO_COLUMNA` (encabezados), en los catálogos y en las reglas de datos se conserva cuando vuelvas a correr la semilla. Si habías cambiado la carpeta de entrada de algún archivo, vuelve a dejar la de fábrica: `\\192.168.50.13\q\CYBER\C_486\{AAAA}\{MES}\{DD}\`.

```sql
USE [BNABAJ_486];
UPDATE cfg.PARAMETRO SET VALOR = N'192.168.90.10:1521/NOMBRE_SERVICIO' WHERE CLIENTE = '486' AND CLAVE = 'CYBER_ORACLE_ORIGEN';
-- UPDATE cfg.PARAMETRO SET VALOR = N'<tu valor>' WHERE CLIENTE = '486' AND CLAVE = N'<clave>';   -- uno por cada parámetro tuyo
```

### 4. Contraseñas y conexión a CYBER

Conviene cambiar la contraseña de Oracle de SACASIG y la del ZIP con el DBA y Operación. Con las nuevas:

1. Edita en tu equipo `sql/instalacion/03_parametros_y_credenciales.sql`: origen con puerto y servicio, usuario, contraseña de Oracle, contraseña del ZIP y usuario y contraseña de SQL Server de CYBER (o vacíos).
2. Córrelo. Al terminar, bórralo o deja otra vez los `<<…>>`; no lo subas con los valores.

Ese script guarda las credenciales cifradas, crea los dos servidores vinculados (SQL Server de CYBER y Oracle), llena el plan de numeración y baja los status como prueba. Si no quieres cambiar las contraseñas todavía, solo corre `EXEC cfg.sp_cyber_conectar;`.

Prueba la conexión y la validación de saldos:

```sql
USE [BNABAJ_486];
EXEC ops.sp_bajar_cyber 'STATUS', @solo_bajar = 1;      -- debe decir "STATUS: n registros bajados"
EXEC ops.sp_arribo_bajar;                                -- baja DELQMST, DMHOSTUP y PHONE_G1
SELECT FECHA, CUENTAS FROM stg.CYBER_HOSTUP ORDER BY FECHA DESC;   -- lo mismo que val.txt, con la fecha en AAAAMMDD
```

- Si sale vacío, revisa primero el paso 2: con el parámetro vacío o el procedimiento viejo no se baja nada.
- Debe mostrar lo mismo que `val.txt`: `DMHOSTUP` es fecha sin hora y no hay que hacer nada.
- Si `ops.sp_arribo_bajar` marcara error en `to_char`, pon `UPDATE cfg.PARAMETRO SET VALOR = N'DMHOSTUP' WHERE CLIENTE = '486' AND CLAVE = 'CYBER_HOSTUP_EXPR';` y repite (también se leen fechas `DD/MM/AA`).

**SQL Server de CYBER (192.168.50.53 y 192.168.50.51).** En la 50.53 están las quejas de teléfonos (telbaj, telbaj1, TENOVA1), igual que en `G4_025_TELEFONOS`; en la 50.51, el plan de numeración (`PNM_TABLA`). El script 03 crea los dos servidores vinculados con `EXEC cfg.sp_telbaj_conectar;` y llena `cfg.PLAN_NUMERACION`. En el script pon el usuario y la contraseña de SQL Server de CYBER (se guardan como credencial `CYBER_SQL`), o déjalos vacíos para entrar con la cuenta de Windows del servicio de SQL Server. Para hacerlo sin el script:

Cada servidor tiene su propia credencial porque sus usuarios y contraseñas son distintos: `CYBER_SQL` para el 50.53 y `PNM_SQL` para el 50.51. Si no capturas `PNM_SQL`, el vínculo del 50.51 usa `CYBER_SQL`. Después de capturar o cambiar cualquiera de las dos, corre `EXEC cfg.sp_telbaj_conectar;` para recrear los vínculos.

```sql
USE [BNABAJ_486];
INSERT INTO cfg.CAPTURA_CREDENCIAL (SISTEMA, USUARIO, CLAVE) VALUES ('CYBER_SQL', N'usuario 50.53', N'contraseña 50.53');   -- quejas
INSERT INTO cfg.CAPTURA_CREDENCIAL (SISTEMA, USUARIO, CLAVE) VALUES ('PNM_SQL', N'usuario 50.51', N'contraseña 50.51');      -- plan de numeración
EXEC cfg.sp_telbaj_conectar;                                   -- crea [192.168.50.53] con CYBER_SQL y [192.168.50.51] con PNM_SQL
EXEC ops.sp_telefonos_refrescar_cyber;                         -- quejas y plan de numeración (mensajes en pantalla)
SELECT COUNT(*) AS RANGOS FROM cfg.PLAN_NUMERACION;            -- debe ser > 0
```

- Si falla con "proveedor no registrado", el servidor no tiene MSOLEDBSQL: pon `UPDATE cfg.PARAMETRO SET VALOR = N'SQLNCLI11' WHERE CLIENTE = '486' AND CLAVE = 'TELBAJ_PROVEEDOR';` y repite.
- Si un servidor se conecta por otra dirección o nombre, ponla en `TELBAJ_ORIGEN` (quejas) o `PNM_ORIGEN` (plan). Si el plan cambia de servidor, `PNM_LINKED_SERVER`; si cambia de tabla, `PNM_TABLA` (base.esquema.tabla con LADA, SERIE, NUMINI, NUMFIN y TIPORED).
- Después, cada asignación vuelve a leer las quejas y el plan. Si el plan queda vacío, todos los teléfonos salen como fijos.

### 5. Accesos

Revisa que `@base` en `sql/instalacion/04_accesos_remotos.sql` diga `BNABAJ_486` y córrelo. Se saltan `sa`, los sysadmin, el dueño de la base y quien corre el script.

### 6. Migración (cuando corresponda)

Solo si todavía no se ha migrado desde FoxPro. Si ya está migrado, sáltala.

**6.1 Actualizar el procedimiento de migración.** Abre `sql/80_sp_migracion.sql` y córrelo completo. Solo reemplaza procedimientos y no toca datos. Revisa:

```sql
USE [BNABAJ_486];
SELECT name, modify_date FROM sys.procedures
 WHERE name IN ('sp_migrar_486', 'sp_mig_leer', 'sp_mig_diagnostico');   -- tres renglones, con la fecha de hoy
```

**6.2 Exportar los DBF.** Copia el `cyber/486/EXPORTAR_MIGRACION.prg` a la PC de FoxPro y córrelo (`DO EXPORTAR_MIGRACION.prg`).

- En la ventana final no debe aparecer PURGA, y en BLACKLIST no deben faltar TELEFONO ni FECHA.
- El programa cambia por apóstrofo las comillas dobles y las tipográficas (‘ ’ “ ” ´ `), y por espacio los caracteres de control y los bytes que no existen en Windows-1252.
- Exporta todo de nuevo: los CSV anteriores no sirven.

**6.3 Copiar los CSV al servidor.** Cópialos a `C:\MIGRA486\` **del servidor** y reemplaza los que ya estaban. SQL Server lee esa carpeta del servidor, no la de la PC de FoxPro: si ahí quedó un CSV viejo, falla aunque el nuevo esté bien.

**6.4 Revisar sin escribir:**

```sql
USE [BNABAJ_486];
EXEC ops.sp_migrar_486 @carpeta = N'C:\MIGRA486\';
```

Detalle de cada aviso: *Migración paso a paso Banbaj 486*.

**6.5 Si un CSV no se puede leer.** Sale el error 50905 con lo que ve el servidor, sin datos del banco:

```
C:\MIGRA486\HISTORIA.csv: SQL Server no pudo leer el CSV (…). El servidor ve 1804214 renglones, modificado el 2026-11-17 20:40, … bytes.
Casi todos traen 62 comillas; con otro número: 1 (renglones 151946: comillas dentro de un campo). Caracteres raros: U+2019 en 3 renglones (primero el 151946).
```

- **Fecha de modificación anterior a la última exportación:** el servidor tiene un CSV viejo; repite el 6.3.
- **Comillas con otro número:** el CSV salió con un programa anterior; repite el 6.2 y el 6.3.
- **Caracteres raros:** mándame los códigos `U+…` y los agrego a la limpieza del programa.
- Para ver un renglón y sus vecinos enmascarados (letra = `x`, dígito = `9`, raros = `<U+…>`), con cuántas comillas y campos tiene cada uno:

```sql
USE [BNABAJ_486];
EXEC ops.sp_mig_diagnostico N'C:\MIGRA486\HISTORIA.csv', 151946;
```

El renglón 1 es el encabezado, igual que en el Bloc de notas. Con HISTORIA el diagnóstico tarda un par de minutos.

**6.6 Cargar.** Si los avisos están bien (si ya cargaste algo, agrega `@reemplazar = 1`):

```sql
USE [BNABAJ_486];
EXEC ops.sp_migrar_486 @carpeta = N'C:\MIGRA486\', @confirmar = 1;
```

Carga todo en una sola transacción: si algo falla, no queda nada a medias. Al final pasa lo cargado a la llave por riesgo (`ops.sp_llave_riesgo_migrar`): la llave del DAT es `RIESGO` (en TDC el ACC_NUM) y la armada se queda en `CUENTA` y en `CTA_BANCO`. Antes de cargar revisa la llave: si en el DAT hay una CUENTA vacía o repetida, o un riesgo TDC vacío, de más de 20 caracteres o repetido, no carga nada (error 50913); la revisión con `@confirmar = 0` lista esos casos para corregirlos en FoxPro. El campo REE (estructura, `U1ARCOD3`) viene del DAT de FoxPro tal cual y la primera actualización lo recalcula con las mismas reglas.

La ETIQUETA6 (REE) viene en `DAT.DBF` y se conserva tal cual. Al cargar, `ops.sp_etiqueta6_desde_cyber` completa con CYBER (`U1EXT2`) solo las cuentas que la traen vacía; no pisa lo que trae FoxPro. Si el servidor vinculado todavía no está, sale un aviso; córrelo a mano antes de la primera asignación (`EXEC ops.sp_etiqueta6_desde_cyber @confirmar = 1;`).

**6.7 Revisar lo cargado:**

```sql
USE [BNABAJ_486];
SELECT COUNT(*) AS CUENTAS, MIN(FE_ASIG) AS PRIMERA, MAX(FE_ASIG) AS ULTIMA,
       SUM(CASE WHEN FE_ASIG IS NULL THEN 1 ELSE 0 END) AS SIN_FECHA FROM dat.DAT_486;    -- SIN_FECHA debe ser 0 (fechas AAAA/MM/DD)
SELECT ESTATUS, COUNT(*) FROM dat.HISTORIA_FOLIO WHERE CLIENTE = '486' GROUP BY ESTATUS;   -- A = activas del DAT, B = periodos anteriores
SELECT COUNT(*) FROM dat.HISTORIA_FOLIO WHERE CLIENTE = '486' AND ESTATUS = 'B' AND FE_ALTA IS NULL;   -- periodos anteriores, sin fechas
```

**6.8 Borrar** `C:\MIGRA486\` en los dos equipos (trae datos de clientes).

### 7. Job

- Si todavía no lo creas, corre `sql/instalacion/02_crear_job_486.sql` con `@base = N'BNABAJ_486'`.
- **Durante el paralelo con FoxPro, o mientras no funcione la conexión a CYBER del paso 4,** apaga lo que escribe en CYBER o manda correos, para que solo FoxPro toque CYBER:

```sql
USE [BNABAJ_486];
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486'
   AND CLAVE IN ('ARRIBO_AUTOMATICO', 'RETIRO_AUTOMATICO', 'RETIRO_CYBER_AUTOMATICO', 'ACT_CYBER_AUTOMATICO',
                 'BLANQUEO_AUTOMATICO', 'CONFIRMACION_AUTOMATICA', 'CUADRE_AUTOMATICO');
```

- **En producción** ponlos en `'1'` con la misma consulta y enciende el job:

```sql
EXEC msdb.dbo.sp_update_job @job_name = N'Banbaj 486 diario', @enabled = 1;
```

### 8. Pruebas de entorno (antes del paralelo)

Corre en SSMS, en orden, los scripts de `pruebas_entorno/` (ver su `LEEME.md`). Prueban con los archivos reales del día, sin escribir en CYBER y con los correos redirigidos a tu dirección. Termina con `08_modo_prueba_apagar.sql`.

### 9. Verificar

Primero el diagnóstico completo, que revisa conexiones, carpetas, escritura de archivos, ZIP, correo, jobs y configuración (ver *Diagnóstico del entorno* en el manual). Lo que salga en FALLA trae en `QUE_HACER` el comando para corregirlo:

```sql
USE [BNABAJ_486];
EXEC ops.sp_diagnostico;
```

El script `sql/instalacion/07_diagnostico.sql` trae además consultas de detalle por tema.

```sql
USE [BNABAJ_486];
SELECT CLAVE, VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486'
 AND CLAVE IN ('CYBER_ORACLE_ORIGEN', 'CYBER_HOSTUP_EXPR', 'ARRIBO_SDOS_MIN_PCT', 'ARRIBO_AUTOMATICO', 'ACT_CYBER_AUTOMATICO',
               'RETIRO_AUTOMATICO', 'RETIRO_CYBER_AUTOMATICO', 'BLANQUEO_AUTOMATICO', 'CONFIRMACION_AUTOMATICA',
               'CUADRE_AUTOMATICO', 'EXPORTAR_AUTOMATICO', 'AVISO_ARCHIVOS',
               'VALIDAR_LAYOUT', 'VALIDAR_DATOS', 'ETIQUETA6_BLANQUEO', 'LLAVE_RIESGO_MIGRADA', 'TEL_DEPURACION')
 ORDER BY CLAVE;
SELECT PROCESO, CODIGO, PATRON_NOMBRE, NUM_COLUMNAS FROM cfg.ARCHIVO WHERE CLIENTE = '486' AND ACTIVO = 1 ORDER BY PROCESO, ORDEN;   -- ACT en .txt, ASIG en .csv; TDC 100 y Consumo 115
SELECT a.CODIGO, c.PATRON_ENCABEZADO FROM cfg.ARCHIVO_COLUMNA c JOIN cfg.ARCHIVO a ON a.ID_ARCHIVO = c.ID_ARCHIVO
 WHERE a.CLIENTE = '486' AND c.CAMPO_DESTINO = 'SALDO2';                                                -- sin '<= 6'
SELECT CATALOGO, COUNT(*) AS VALORES FROM cfg.CATALOGO WHERE CLIENTE = '486' GROUP BY CATALOGO;              -- 10 catálogos
SELECT CODIGO, COUNT(*) AS REGLAS FROM cfg.VALIDACION_DATO WHERE CLIENTE = '486' GROUP BY CODIGO;             -- reglas por archivo
SELECT ARCHIVO, CAMPO, PATRON_ENCABEZADO, ESTADO FROM cfg.v_LAYOUT WHERE ESTADO NOT IN ('OK', 'DERIVADO', 'SIN ARCHIVO');   -- vacío, o lo que el último archivo no traía
SELECT * FROM cfg.CYBER_CAMPO;                                                                         -- ESTATUS, ABAN_SR, ABAN_CR, SDO_CYBER
SELECT * FROM cfg.v_CATALOGO WHERE CATALOGO LIKE 'ETIQUETA6%';
SELECT COUNT(*) AS LADAS FROM cfg.PHNVAL;                                                             -- 459 al cargarla
EXEC ops.sp_diario_486 @fecha = '2026-11-14';   -- sábado: debe contestar FIN DE SEMANA sin hacer nada
```

Para AEM y MIS (si aún no tienen login):

```sql
USE [BNABAJ_486];
EXEC ops.sp_vistas_usuario_refrescar @id_corrida = <última corrida OK>, @forzar = 1;     -- bajada de CYBER y tablas
SELECT TOP (10) * FROM aem.DAT_486;
SELECT COUNT(*) AS RETIROS_HOY FROM aem.RETIROS_HOY;
EXEC cfg.sp_vista_usuario_login 'AEM', 'aem_banbaj', N'<contraseña>';                       -- la contraseña no se guarda
EXEC cfg.sp_vista_columna_alta 'MIS', N'CUENTA', 'DAT', N'CUENTA2';
EXEC cfg.sp_vista_columna_alta 'MIS', N'<ENCABEZADO>', 'MAESTRA', N'<encabezado de la base maestra>';
UPDATE cfg.VISTA_USUARIO SET ACTIVO = 1 WHERE CLIENTE = '486' AND VISTA = 'MIS';
EXEC ops.sp_vistas_usuario_armar;
EXEC cfg.sp_vista_usuario_login 'MIS', 'mis_banbaj', N'<contraseña>';
```

La columna MAESTRA (para MIS) se llena con cada asignación, que es cuando se guarda la base maestra por cuenta.

Permisos de Oracle del usuario de `CYBER_ORACLE`: la lista completa está en `cyber/486/ARRIBO_MANUAL.md`.

Cuando todo cuadre, borra el respaldo de parámetros: `DROP TABLE dbo.PARAMETRO_ANTES;`.

### 10. Limpieza (cuando ya estés en producción)

Dos scripts de `sql/instalacion/`, se corren una vez y a mano (el `08_limpiar_salidas_retiradas.sql` va en el paso 2, al actualizar). Cada uno viene con `@confirmar = 0` (solo muestra lo que borraría): se revisa la lista, se cambia a `1` y se corre otra vez.

- `05_limpiar_migracion.sql`: borra `ops.sp_migrar_486`, `ops.sp_llave_riesgo_migrar`, `ops.fn_mig_faltan` y las tablas y vistas de paso `stg.MIG_*`. No borra `ops.sp_mig_leer` ni `ops.sp_mig_diagnostico` (`sql/18_sp_lectura_csv.sql`), que siguen usando las cargas de exclusiones. No toca el DAT, el histórico, los pagos, las etiquetas ni las exclusiones.
- `06_limpiar_pruebas.sql`: borra los `ops.sp_prueba_*`, `ops.PRUEBA_PARAM`, `ops.PRUEBA_CORRIDA` y las corridas de lectura de prueba (`PROCESO = 'PRUEBA'`) con lo que dejaron. No borra las corridas ACT y ASIG del paso 7 de las pruebas: quedan en la bitácora como REVERTIDA. Los parámetros `CORREO_PRUEBA_PARA` y `CYBER_SOLO_LECTURA` se quedan (vacío y 0).

Se detienen sin borrar nada si: hay una corrida en proceso; el DAT está vacío; hay TDC sin `CTA_BANCO` y no se ha corrido el cambio de llave por riesgo (`05`); el modo de prueba sigue encendido; `CORREO_PRUEBA_PARA` tiene una dirección o `CYBER_SOLO_LECTURA` está en 1; o hay asignaciones de prueba sin revertir (`06`).

Dejan `MIGRACION_LIMPIA = 1` y `PRUEBAS_LIMPIAS = 1`: `sql/80_sp_migracion.sql` y `sql/85_sp_pruebas_entorno.sql` no vuelven a crear nada, así que se puede seguir corriendo todo `sql/` al actualizar. Para volver a probar, borra `PRUEBAS_LIMPIAS` y corre `sql/85_sp_pruebas_entorno.sql`.

Al terminar, borra `C:\MIGRA486\` y `C:\Confidencial\BANBAJ\486\PRUEBA\`: traen datos de clientes.

### 11. Si llega el correo de validación de la entrada

Cuando llega un archivo que no cuadra (por ejemplo, un Hipotecario), la corrida se detiene antes de tocar el DAT y llega `VALIDACION_ENTRADA_486` con qué falta y qué hacer. Lo usual:

```sql
USE [BNABAJ_486];
EXEC cfg.sp_layout_cambiar 'MAESTRA_HIPO', 'SDO_ACT', N'encabezado como viene en el archivo';   -- encabezado que cambió
EXEC cfg.sp_catalogo_alta 'ESTATUS_TDC', N'VEN1', N'';                                           -- estatus nuevo válido
SELECT * FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = <corrida> ORDER BY DETIENE DESC;          -- todo lo que encontró
EXEC ops.sp_asignacion_486 @fecha = '<AAAA-MM-DD>';                                               -- volver a correr
```

Detalle: *Flujo y diagramas*, sección 09.

## Teléfonos por diferencia

Para pasar a `TEL_DEPURACION = DIFERENCIA`, el DBA de CYBER instala primero `cyber/486/oracle/JSP_TELEFONOS_DEPURA_486.sql`: crea la tabla `RCVRY.JSP_TAB_TEL_DEPURA_486` (los cambios que manda Banbaj: I = inactivar, A = activar, N = nuevo) y el store, que revisa que estén completos, inactiva y activa sin tocar gestores de queja, llena `JSP_VALIDADOR_TELEFONOS` y anota cada etapa en `RPT_LOG_CYBER` con la bandera 416. En el encabezado vienen los `GRANT`; el usuario de `CYBER_ORACLE` además necesita `SELECT` en `RCVRY.PHONE` para la foto. Después:

```sql
USE [BNABAJ_486];
UPDATE cfg.PARAMETRO SET VALOR = 'DIFERENCIA' WHERE CLIENTE = '486' AND CLAVE = 'TEL_DEPURACION';
```

La primera vez conviene verlo sin tocar CYBER: después de la asignación, con los saldos arriba, corre `EXEC ops.sp_tel_depura_calcular <corrida>;` y revisa el renglón `TEL DIFERENCIA` de la bitácora (cuántos se inactivan, activan y son nuevos). Si los números se ven bien, deja que el job siga. Para regresar a la remesa completa: `VALOR = 'ACTUAL'`.

Con `DIFERENCIA`, el SCBTEL trae solo los teléfonos nuevos; si no hay, no llega aviso de SCBTEL.

## Avisos al equipo de asignaciones

- El primer correo de archivos listos trae solo el SCBSDOS (y el SCBPAG).
- Cuando suben los saldos, llega otro aviso con los gescar de nuevas, reasignadas y sin teléfono (`SCBACTH_SINTEL.TXT`).
- Enseguida corre la depuración de teléfonos. Si la remesa en CYBER tiene los mismos renglones que nuestro archivo, llega el aviso del SCBTEL. **El SCBTEL no se sube antes de ese aviso.** Si no cuadra, llega un hallazgo y no sale el SCBTEL.
- Puede haber dos asignaciones el mismo día (una por segmento), cada una con su aviso de archivos y su confirmación.
- Una base con riesgos repetidos, idéntica a la del día anterior o con riesgos con letras se detiene con `VALIDACION_ENTRADA_486`.
- AEM no recibe `MX_G1MCT_DVBJIG_*` en Cyber_00: las cuentas retiradas del día están en `aem.RETIROS_HOY`.
