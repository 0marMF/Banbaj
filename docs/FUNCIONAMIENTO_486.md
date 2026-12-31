---
title: "Banbaj 486 · Cómo funciona"
subtitle: "Asignación, actualización y retiro del cliente 486 (Banco Bajío) en SQL Server"
date: "Noviembre 2026"
---

# Para qué sirve

Banbaj sustituye los programas de Visual FoxPro del cliente 486 (Banco Bajío). Recibe los archivos del banco, mantiene el DAT y el histórico de folios, y genera los archivos planos y los scripts que se arriban a CYBER. También manda los correos del proceso.

**Proceso autónomo.** El job corre la actualización y la asignación, escribe los archivos, avisa a asignaciones y, en cuanto detecta que se subieron los planos, corre solo las depuraciones en CYBER. A mano queda subir los planos de ancho fijo; ver *Qué hace solo y qué se hace a mano*. Los diagramas de cada flujo están en *Flujo y diagramas Banbaj 486* (`docs/flujo/`).

En producción todo corre dentro de SQL Server: la carga de archivos, las reglas, la escritura de archivos, el ZIP de retiros, los correos y las consultas a CYBER. No hay Python ni otro lenguaje en la operación.

Este documento explica cómo funciona por dentro. La instalación, la migración y la operación paso a paso están en el *Manual de migración, instalación y operación*.

# Visión general

## Lo que entra y lo que sale

| Entra | De dónde | Cuándo |
|---|---|---|
| Saldos de TDC, Consumo e Hipotecario (`SERTEC_Saldos_*.txt`) | Banco, `C:\Confidencial\BANBAJ\486\ENTRADAS\<año>\<mes>\<día>\` | Lunes a viernes |
| Pagos del día (`SERTEC_Pagos*.txt`) | Banco, misma carpeta | Lunes a viernes |
| Bases maestras completas de TDC, Consumo e Hipotecario (`BASE MAESTRA_*.csv`) | Banco, misma carpeta | Algunos días, siempre después de la actualización |
| Solicitudes de retiro y etiquetas | Operación (CSV) | A mano |
| Quejas de teléfonos y plan de numeración | CYBER (SQL Server) | En cada asignación |
| Status, correos, teléfonos y pagos de CYBER | CYBER (Oracle) | A mano |

La actualización toma sus archivos solo en `.txt` y la asignación las bases maestras solo en `.csv` (el patrón de cada uno está en `cfg.ARCHIVO.PATRON_NOMBRE`). Los `.txt` del banco vienen separados por comas, con comillas opcionales, y se leen igual que un CSV.

Cada columna de las bases maestras se busca por su **encabezado** (`cfg.ARCHIVO_COLUMNA.PATRON_ENCABEZADO`), no por su posición: si el banco las cambia de lugar no hay que hacer nada. El número de columnas se cuenta en el encabezado del archivo, así que tampoco hay que tocar `NUM_COLUMNAS`. Si el banco le cambia el nombre a una columna que usamos, el equipo de asignaciones actualiza la matriz con `cfg.sp_layout_cambiar` (ver *Validación de la entrada*). Layout: TDC con 100 columnas y Consumo con 115. `SALDO2` se lee de `MONTO A CUBRIR PLAZOS PAGO LIQUIDACION` (TDC) y `MONTO A PAGO LIQUIDACION PLAZOS` (Consumo), sin la leyenda `<= 6`. En TDC, el saldo actualizado viene vacío en VEN2 y VEN3: se toma el saldo PRIME.

Desde dic-2026 la carpeta de entrada es `C:\Confidencial\BANBAJ\486\ENTRADAS\` en el servidor (antes `Q:` = `\\192.168.50.13\q`).

| Sale | Para qué |
|---|---|
| Archivos planos (SCBSDOS, SCBTEL, SCBPAG, sub_mst, sub_mail, gescar, devolución) | Arribo manual a CYBER. Quedan en `C:\Confidencial\BANBAJ\486\SALIDAS\<aaaammdd>_corrida<id>\` del servidor |
| Scripts de Oracle (saldos, vencido, pago mínimo, PVS y REE, retiro, teléfonos, blanqueo) | Se corren en CYBER. Quedan en la subcarpeta `cyber\` de la corrida |
| ZIP de retiros con contraseña | Correo de devolución a Operación |
| Correos | Operación, AEM y equipo de asignaciones |

## Piezas

| Pieza | Qué es |
|---|---|
| Base de datos `BNABAJ_486` | Todas las tablas, catálogos y procedimientos |
| Job **Banbaj 486 diario** | Agente de SQL Server: cada 30 minutos, lunes a viernes de 07:00 a 22:00, seis pasos (`ops.sp_paso_actualizacion`, `_cuadre`, `_asignacion`, `_arribo`, `_correos`, `_cierre`) |
| Job **Banbaj 486 respaldo** | Diario 23:00: respaldo completo de la base en `D:\Respaldos_BD_BNBJ\` (`ops.sp_respaldar_bd`) |
| Job **Banbaj 486 respaldo log** | Cada hora: respaldo del log en `D:\Respaldos_BD_BNBJ\LOG\` (con modelo FULL) |
| Job **Banbaj 486 administrador BD** | Diario 05:00: revisión de la base como administrador; domingos, índices y estadísticas (`ops.sp_administracion_bd`) |
| Job **Banbaj 486 mantenimiento** | Domingos 06:00: retención de datos viejos y prueba de restauración (`ops.sp_mantenimiento`) |
| Servidor vinculado `[CYBER]` | Oracle de CYBER (proveedor OraOLEDB). Usuario y contraseña cifrados en la base |
| Servidor vinculado `[192.168.50.53]` | SQL Server de CYBER donde están `telbaj`, `telbaj1` y `TENOVA1` |
| `PNM_TABLA` en `[192.168.50.51]` | Plan de numeración (servidor vinculado `PNM_LINKED_SERVER`) |
| Database Mail, perfil `asig.486.cdmx` | Envío de correos |
| Automatización OLE | Escritura de archivos en disco |
| `xp_cmdshell` + 7-Zip | ZIP con contraseña de los retiros |

## Esquemas de la base

| Esquema | Contenido |
|---|---|
| `cfg` | Catálogos y configuración: archivos de entrada, salidas, reglas, homologación, parámetros, exclusiones, etiquetas, plan de numeración, credenciales |
| `dat` | Datos del negocio: DAT, histórico de folios, consecutivo, pagos arribados, bases maestras recibidas |
| `stg` | Tablas de paso donde se cargan los archivos del día |
| `ops` | Procesos: corridas, bitácora, devoluciones, teléfonos, correos, salidas generadas, respaldos y los procedimientos |
| `mail` | Plantillas, listas, destinatarios y envíos de correo |

La idea central es que casi todo es configurable sin tocar código: qué archivos se esperan, qué columnas tienen, qué reglas se aplican, qué salidas se generan y con qué formato, y a quién se mandan los correos.

# Flujo diario

![Flujo diario](flujo/img/02_flujo_diario.png)

El job corre cada 30 minutos, de lunes a viernes, **seis pasos**; ninguno repite lo que ya quedó hecho. Si la actualización, la asignación o el arribo fallan, el job **se bloquea** (ver *Controles*):

1. **Actualización:** si todavía no corre la del día y ya están sus archivos, la corre.
2. **Cuadre de pagos:** revisa que los pagos del SCBPAG se vean en CYBER; a la hora límite cierra y avisa lo que no subió.
3. **Asignación:** solo con la actualización del día OK. Corre las bases maestras que ninguna corrida ha cargado, de la carpeta de hoy y de los últimos días (`ASIG_DIAS_ATRAS`), de la más vieja a la más nueva, **cada una con la fecha de su nombre** (la fecha en que llegó). Una base atrasada no les cambia a las cuentas existentes los campos de una actualización más nueva y manda hallazgo. Una segunda base del mismo segmento el mismo día corre como otra asignación; la misma base nunca se asigna dos veces. Cada asignación tiene sus archivos, su retiro y su arribo a CYBER.
4. **Arribo:** saldos arriba, gescar, teléfonos, SCBTEL, recordatorios y fin de asignación de las asignaciones de hoy.
5. **Correos:** si Database Mail no pudo mandar algún correo, avisa una vez; se reenvían a mano con `ops.sp_reenviar_correos`.
6. **Cierre:** desde las 21:30 manda una vez el correo de cierre del día, con la conciliación DAT contra CYBER (ver *Controles*).

`ops.sp_diario_486` corre los seis en orden (para correr el día a mano).

## Controles

- **Bloqueo del job.** Bloquean: la actualización o la asignación con error (incluidas las validaciones que la detienen), los gescar que no se generan, no se escriben completos o no se avisan, no poder escribir los archivos y el cierre del retiro. Solo avisan: cuadre de pagos, teléfonos, correos, blanqueo y lo que se ejecuta en CYBER. Bloqueado, los pasos 1 a 4 no hacen nada; el 5 (correos) sigue. Llega el hallazgo "Job bloqueado". Se revisa, se corrige y se libera: `EXEC ops.sp_liberar_job @motivo = N'...';` (queda quién, cuándo y por qué en `ops.JOB_BLOQUEO`). Estado: `EXEC ops.sp_job_estado;`.
- **Archivo a medio copiar.** No se lee un archivo modificado hace menos de `ARCHIVO_MIN_ESTABLE` minutos (10): el job espera a la siguiente vuelta; a mano se detiene (50026).
- **Volumen contra la base anterior.** Una base con menos del `ASIG_MIN_PCT_BASE_ANTERIOR` % (50) de las cuentas de la anterior del mismo segmento detiene la asignación (50027). Si es correcta: `EXEC sp_set_session_context N'BANBAJ_ACEPTA_VOLUMEN', N'1';` y se corre a mano.
- **Cuadre de conteos** (`CUADRE CORRIDA`): lo que entró de las bases = layout + excluidas; cada cuenta quedó en el DAT, en devolución o de baja; el SCBSDOS trae todo el DAT. Si no cuadra, la asignación falla (50960) y se revierte.
- **Recuento en disco** (`ARCHIVO VERIFICADO`): cada archivo escrito se vuelve a contar y debe traer los renglones generados; si no, se detiene antes del ZIP y del aviso.
- **Verificación en CYBER** (`CYBER VERIFICADO`, `ops.sp_cyber_verificar`): después de ejecutar los scripts de la actualización y el retiro, se baja de CYBER cómo quedaron las cuentas y se compara con lo mandado. Si algo no quedó, llega el hallazgo "Actualización en CYBER sin aplicar" con el script a correr a mano.
- **Conciliación DAT contra CYBER** (`ops.sp_conciliar_cyber`, con el cierre): cuentas activas en CYBER que no están en el DAT y al revés; las de asignaciones con saldos por subir no cuentan. Con diferencias llega un hallazgo; detalle en `ops.CONCILIACION`.
- **Cierre del día** (`CIERRE_DIARIO_486`): corridas, conteos, pendientes, bloqueos, lo hecho a mano y por quién, errores y controles.
- **Respaldo de la base** (job diario 23:00): respaldo completo verificado en `D:\Respaldos_BD_BNBJ\`, se guardan 14 días.
- **Retención y restauración** (job semanal): borra salidas de más de 90 días, bitácora de más de un año y cuerpos de correo de más de 180 días; prueba que el último respaldo del DAT se pueda restaurar y restaura de verdad el último respaldo de la base en una base temporal con `DBCC CHECKDB` (`ops.MANTENIMIENTO`).
- **Log del DAT** (`ops.DAT_CAMBIO_DIRECTO` y `ops.DAT_CAMBIO_DETALLE`): lo que una persona cambia a mano queda con quién, desde dónde, qué ejecutó y cada campo antes y después; lo de corridas y del job, solo el resumen.
- **Administración de la base** (`sql/66`): respaldo del log cada hora (con modelo FULL), comandos para restaurar a una hora (`ops.sp_comandos_restaurar`), job propio **Banbaj 486 administrador BD** (diario 05:00: revisión como DBA con `ops.sp_revision_dba` y hallazgo si algo falla; índices y estadísticas los domingos), y vigilancia del Agente y de los jobs (`ops.sp_vigilar_job`, también desde el Programador de tareas de Windows).
- **Historial.** Cambios de parámetros en `cfg.PARAMETRO_HISTORIAL` (antes, después, quién); cambios escritos a mano sobre el DAT en `ops.DAT_CAMBIO_DIRECTO` (quién, columnas, cómo estaba).

Cada proceso es una **corrida** (`ops.CORRIDA`) con número, tipo (ACT, ASIG, RET, ETI), fecha, estatus, mensaje, cómo se ejecutó (`ORIGEN`: `JOB` o `MANUAL`) y quién (`USUARIO`). Cada paso deja un renglón en `ops.BITACORA`, también con `ORIGEN` y `USUARIO`.

## Qué hace solo y qué se hace a mano

![Vista general](flujo/img/01_vista_general.png)

| Paso | Quién | Cómo |
|---|---|---|
| Correr el proceso del día (actualización y asignación) | **Job** | Cada 30 minutos (`ops.sp_diario_486`) |
| Escribir los archivos planos y los scripts en la carpeta de la corrida | **Job** | `ops.sp_exportar_auto` (`EXPORTAR_AUTOMATICO`) |
| Avisar a asignaciones que ya están los archivos (ARCHIVOS\_LISTOS\_486) | **Job** | `ops.sp_aviso_archivos` (`AVISO_ARCHIVOS`) |
| Aplicar las devoluciones, con tope de 50 % por segmento | **Job** | `ops.sp_retiro_decidir` (`RETIRO_AUTOMATICO`) |
| Archivos de retiro, ZIP, correo de devolución y RETIRO en CYBER | **Job** | `ops.sp_retiro_cerrar` (`RETIRO_CYBER_AUTOMATICO`) |
| Scripts de la actualización en CYBER (`ACT_SALDOS`, `ACT_VENCIDO`, `ACT_PAGMIN`, `ACT_PVS_REE`) | **Job** | `ops.sp_act_cyber` (`ACT_CYBER_AUTOMATICO`) |
| Subir a CYBER los planos de ancho fijo (SCBSDOS, SCBTEL, SCBPAG, gescar), cada uno cuando llega su aviso | Asignaciones | Cargador de CYBER |
| Gescar de nuevas, reasignadas y sin teléfono en cuanto subieron los saldos (SCBSDOS) | **Job** | `ops.sp_arribo_automatico` (`ARRIBO_AUTOMATICO`) |
| Depuración de teléfonos con la bandera 416 encendida y SCBTEL en cuanto subieron los saldos. Con `TEL_DEPURACION = DIFERENCIA` se compara una foto de `PHONE` con nuestro archivo y a CYBER solo sube lo que cambia (`JSP_TELEFONOS_DEPURA_486`); el SCBTEL lleva solo los nuevos y, si no hay, no sale. Con `ACTUAL`, remesa completa y `JSP_TEL_REMESA_486_BANBAJ` | **Job** | `ops.sp_arribo_automatico` |
| Depuración de correos (`JSP_CORREOS_486_BANBAJ`) después de la de teléfonos | **Job** | `ops.sp_arribo_automatico` |
| Blanqueo de status (días 1 a 10) | **Job** | `ops.sp_blanqueo_automatico` (`BLANQUEO_AUTOMATICO`) |
| Fin del arribo y correo CONFIRMACION\_ASIG\_486 | **Job** | `ops.sp_confirmar_asignacion` (`CONFIRMACION_AUTOMATICA`) |
| Cuadre de pagos contra CYBER (avisa si a las 17:00 falta alguno) | **Job** | `ops.sp_cuadre_automatico` (`CUADRE_AUTOMATICO`) |
| Atender el correo de hallazgos | Asignaciones | Trae qué pasó y el comando para resolverlo |

En un día normal: llega ARCHIVOS\_LISTOS\_486 con el SCBSDOS → asignaciones lo sube → el job detecta los saldos y escribe los gescar de nuevas, reasignadas y sin teléfono (aviso), corre la depuración de teléfonos y, si cuadra, escribe el SCBTEL (aviso) y corre la de correos → asignaciones sube los gescar y el SCBTEL → el job detecta el SCBTEL y manda la confirmación. El SCBTEL va después de la depuración porque la depuración decide qué queda activo y el SCBTEL da de alta lo nuevo. El gescar sin teléfono sale de nuestro archivo de teléfonos: después de la depuración, lo activo en CYBER es eso.

Todo paso automático corre una vez por corrida, deja su paso en la bitácora y, si falla, avisa con el correo de hallazgos; no se reintenta solo. Cada uno se puede correr a mano con el número de corrida (`ops.sp_arribar_cyber`, `ops.sp_act_cyber`, `ops.sp_retiro_cerrar`, `ops.sp_blanqueo_automatico`) y cada uno se apaga con su parámetro. Para volver a dejar solo la generación de archivos:

```sql
USE [BNABAJ_486];
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486'
   AND CLAVE IN ('ARRIBO_AUTOMATICO', 'ACT_CYBER_AUTOMATICO', 'BLANQUEO_AUTOMATICO', 'CONFIRMACION_AUTOMATICA', 'RETIRO_CYBER_AUTOMATICO');
```

## Cómo detecta el job que ya se subieron los planos

![Arribo a CYBER](flujo/img/05_arribo_cyber.png)

En cada vuelta con el día completo, `ops.sp_arribo_automatico` revisa:

| Detecta | Cómo | Hace |
|---|---|---|
| El SCBSDOS ya subió | **Validación de saldos del equipo, por cuenta:** las cuentas del SCBSDOS de *esa* asignación están activas en DELQMST con `DMHOSTUP` del día (`ARRIBO_SDOS_MIN_PCT` = 100: todas). Con dos asignaciones el mismo día, la segunda espera a que la primera tenga sus saldos arriba y valida solo sus propias cuentas; si todas venían en la primera (mismo segmento dos veces) se marca a mano con `EXEC ops.sp_marcar_arribo <id>, 'SALDOS';` | 1. Escribe y avisa los gescar de nuevas, reasignadas y sin teléfono (`ARCHIVOS_DESPUES_SALDOS`). 2. **Teléfonos** (bandera 416 encendida): con `DIFERENCIA`, foto de `PHONE`, diferencia contra `ops.TELEFONO` (freno `TEL_DEPURA_MAX_INACTIVAR_PCT`), solo los cambios a `JSP_TAB_TEL_DEPURA_486` (error 50776 si no cuadran) y `JSP_TELEFONOS_DEPURA_486`; con `ACTUAL`, remesa completa y `JSP_TEL_REMESA_486_BANBAJ`. Apaga la bandera, escribe y avisa el SCBTEL (`ARCHIVOS_DESPUES_DEPURACION_TEL`). 3. **Correos** (con teléfonos OK): correos nuevos en `ADDRESS`, bandera 416, remesa `JSP_TAB_MAIL_REMESA_486`, `JSP_CORREOS_486_BANBAJ` y apaga la bandera |
| El SCBTEL ya subió | Ya llegó al menos el 95 % de los teléfonos que le faltaban a `PHONE_G1` (con `DIFERENCIA`, los nuevos; solo cuenta después de la depuración de teléfonos) | Paso `ARRIBO SCBTEL`; con eso ya puede ir la confirmación |

Lo pendiente sale de una foto que se toma al terminar la asignación, antes de que existan los TXT (`ops.sp_arribo_base`, tabla `ops.ARRIBO_PENDIENTE`); por eso funciona aunque no haya cuentas nuevas. Si nuestro archivo de teléfonos saliera vacío no se ejecuta el procedimiento de CYBER, para no inactivar todo el 486. Detalle en el diagrama 05.

Si una corrida falla, se revierte sola (ver *Respaldo y retroceso*), el job se bloquea y no la vuelve a intentar. Para reintentar se corre a mano y después se libera el job.

# Validación de la entrada

Antes de tocar el DAT, la actualización y la asignación revisan cada archivo. Detalle y diagrama: *Flujo y diagramas*, sección 09.

- **Layout:** cada campo que toma el proceso (`cfg.ARCHIVO_COLUMNA`) tiene que estar en el archivo, obligatorio u opcional (`VALIDAR_LAYOUT`).
- **Datos:** reglas de `cfg.VALIDACION_DATO` sobre el texto tal como llegó (`VALIDAR_DATOS`): importes que no son importes, saldos fuera de rango o negativos, teléfonos con letras o mal medidos, correos sin forma de correo, segmentos y estatus fuera de catálogo, cuentas repetidas, columnas vacías y archivos con muchos menos o más renglones que la última carga buena. Cada regla tiene su tolerancia (`PCT_MAX`).
- Si algo no pasa, se manda `VALIDACION_ENTRADA_486` al equipo de asignaciones con lo que falta, los encabezados nuevos, las anomalías con ejemplos enmascarados y qué hacer. La corrida queda **CANCELADA** (error 50025) y el DAT no cambia. El job no la repite: el equipo corrige y la vuelve a correr con `EXEC ops.sp_asignacion_486 @fecha = '…';` o `ops.sp_actualizacion_486`.

Lo que el equipo puede cambiar sin tocar código:

| Qué | Cómo | Dónde queda |
|---|---|---|
| Encabezado de un campo | `EXEC cfg.sp_layout_cambiar 'MAESTRA_TDC', 'SALDO2', N'encabezado como viene';` | `cfg.ARCHIVO_COLUMNA` + `cfg.LAYOUT_HISTORIAL` |
| Nombre o carpeta de un archivo | `UPDATE cfg.ARCHIVO SET PATRON_NOMBRE = …` | `cfg.ARCHIVO` + `cfg.LAYOUT_HISTORIAL` |
| Etiquetas (estatus, tramo, cartera, tipo de crédito, enfoque, cosecha) | `EXEC cfg.sp_catalogo_alta 'ESTATUS_CONSUMO', N'VALOR', N'ETIQUETA';` | `cfg.CATALOGO` |
| Tolerancia o tope de una regla de datos | `UPDATE cfg.VALIDACION_DATO SET PCT_MAX = … / VALOR = … / ACTIVO = 0` | `cfg.VALIDACION_DATO` |

La semilla (`90_semilla_486.sql`) conserva todos esos cambios al reinstalar: en el layout respeta los renglones marcados con `EDITADO_POR`, y en catálogos y reglas solo agrega lo que falta. Para ver el estado: `SELECT * FROM cfg.v_LAYOUT;` y `SELECT * FROM cfg.v_CATALOGO;`.

# Actualización (ACT)

![Actualización (ACT)](flujo/img/04_actualizacion.png)

Llegan de lunes a viernes los archivos de saldos y pagos.

| Paso | Procedimiento | Qué hace |
|---|---|---|
| 1 | `sp_respaldo` | Foto del DAT antes de tocarlo |
| 2 | `sp_cargar_proceso` | Busca los archivos del día en la carpeta y los carga a `stg` (saldos TDC, Consumo, Hipotecario y pagos) |
| 3 | `sp_homologar_entradas` | Limpia importes (`$`, comas), fechas y textos |
| 4 | `sp_validar 'POST_CARGA'` | Pagos negativos: no se arriban y se avisa al equipo de asignaciones. Pagos del día hábil anterior: solo bitácora |
| 5 | `sp_act_preparar` | Cruza saldos con el DAT (TDC por crédito, Consumo por número de CYBER) y arma los scripts de saldos, vencido y pago mínimo |
| 6 | `sp_validar 'RETIRO'` | Criterios de retiro: TDC cerrada o normalizada, Consumo sin tramo, saldo actual menor o igual a cero |
| 7 | `sp_act_aplicar` | Actualiza saldos en el DAT |
| 8 | `sp_act_pagos` | Arma el SCBPAG con los pagos nuevos (quita los que ya se arribaron), por CUENTA2 (486-folio), y los guarda en `dat.PAGO_ARRIBADO` |
| 9 | `sp_homologar` sobre el DAT | REE por segmento, tramo y tipo (`estructura.prg`) |
| 9b | `sp_temporada_act` | En temporada de descuentos (`SALDOS_TEMPORADA = 1`, noviembre a febrero): SALDO1-3 de TDC y Consumo con el mes de la corrida |
| 10 | `sp_act_script_pvs_ree` | Script `ACT_PVS_REE` que sube PVS y REE a `RCVRY.uda1` (y, en temporada, los saldos que cambiaron) |
| 11 | `sp_generar_salidas 'ACT'` | Genera el SCBPAG |

**Saldos negativos:** suben a CYBER como cero (`NEGATIVO_MODO = CERO`). Una cuenta con saldo menor o igual a cero se va a retiro, así que antes de retirarse CYBER recibe 0 y no un negativo.

**Pagos:** se arriban todos. Si la cuenta no está en el DAT se busca en el histórico (cuentas retiradas) y, si no aparece, se arriba con el crédito tal como llegó.

# Asignación (ASIG)

![Asignación (ASIG)](flujo/img/03_asignacion.png)

Se trabaja siempre con la **base maestra completa** de cada segmento que llegó.

| Paso | Procedimiento | Qué hace |
|---|---|---|
| 1 | Correo `INICIO_ASIG_486` | Aviso de inicio a Operación |
| 2 | `sp_respaldo` | Foto del DAT |
| 3 | `sp_cargar_proceso` | Carga las bases maestras (CSV) y guarda una copia completa de cada una |
| 4 | `sp_validar 'POST_CARGA'` | Números cortados por Excel (notación científica): cancela. Consumo con saldo menor o igual a cero: avisa |
| 5 | `sp_asig_unir_layout` | Une las bases en un solo layout con la estructura del DAT. Riesgo vacío o repetido (dentro de una base o entre segmentos) detiene la asignación y avisa |
| 6 | `sp_homologar` | Reglas de homologación: cuenta TDC, NAME2 vacío → NAME1, direcciones malas, etc. |
| 7 | `sp_asig_devolucion` | Cuentas del DAT del segmento que **no** vienen en la base de hoy → `ops.DEVOLUCION`. Solo para los segmentos cuya base llegó |
| 8 | `sp_asig_existentes` | Cuentas que ya están en el DAT: se actualizan los campos configurados. En la primera asignación del mes de cada segmento quedan con fecha de recepción y de asignación del día, y la de devolución a 30 días (`ASIG_FECHAS_INICIO_MES`). `TRAMO` (SEG_CICLO de Operación) nunca se actualiza: se queda el de la base con que entró la cuenta. El tramo que cambia es `SEG` (ETIQUETA3), con los saldos de cada actualización. Cada base lleva su propio primero de mes: si Consumo llega primero, solo cambian sus cuentas y TDC conserva sus fechas hasta su primera asignación del mes. `ops.sp_diagnostico` muestra qué bases ya tuvieron la suya |
| 9 | `sp_telefonos_refrescar_cyber` | Trae de CYBER las quejas (telbaj del grupo 1) y el plan de numeración vigente |
| 10 | `sp_asig_normalizar_telefonos` | Teléfonos de cuentas nuevas y reasignadas guardados como área + número (`op9.prg`) |
| 11 | `sp_validar 'PRE_ALTA'` | Cuentas en la lista de exclusión (`exc486`) no entran |
| 12 | `sp_asig_alta` | Altas: **REA** si la cuenta tuvo folio antes (se reutiliza), **NVA** con folio consecutivo en el orden de paso.prg (base TDC, CONSUMO, HIPOTECARIO y renglón del archivo). Alta en DAT e histórico. Más de 100 nuevas: correo de alerta |
| 13 | `sp_telefonos` | Teléfonos para CYBER (ver *Teléfonos*) |
| 14 | `sp_correos` | Correos para CYBER (minúsculas, con @, sin "no tiene", sin correos malos, uno por cuenta). En CYBER, `JSP_CORREOS_486_BANBAJ` solo activa e inactiva; los correos nuevos entran con `sp_bajar_cyber 'CORREOS'`. Domicilios: en CYBER solo queda activo el de la última base maestra (versión nueva del procedimiento, `cyber/486/oracle/JSP_CORREOS_486_BANBAJ.sql`) |
| 15 | `sp_generar_salidas 'ASIG'` | SCBSDOS, SCBTEL, sub_mst, sub_mail, gescar de nuevas y reasignadas, copia para MIS |

**Nuevas y reasignadas:** se comparan contra el DAT. Una cuenta que viene en la base y no está en el DAT entra: como REA si tiene historial (incluye las que se retiraron por saldo o por solicitud), como NVA si nunca tuvo folio.

**Devoluciones:** se aplican solas salvo que superen el tope (ver *Retiro*).

# Retiro

`ops.sp_retiro` aplica las devoluciones de una corrida (asignación, actualización o solicitud):

- Da de baja las cuentas en el DAT y cierra su periodo en el histórico con una foto del registro (`DATOS_BAJA`).
- Arma el script de retiro para CYBER (`dmstatus = 'R'`).
- Genera el archivo de devolución para CYBER, el gescar de retiro y la lista de folios retirados.

El retiro por solicitud del banco entra con `ops.sp_retiro_solicitud` (lista de cuentas, folios o créditos en CSV).

## Retiro automático

![Retiro automático](flujo/img/06_retiro.png)

Con `RETIRO_AUTOMATICO = 1`:

1. **Decide** (`ops.sp_retiro_decidir`), justo después de detectar las devoluciones y con el DAT todavía como estaba: por segmento, compara las cuentas a retirar contra las que ese segmento tiene en el DAT. Si ninguno supera el tope (50 % en la asignación, `RETIRO_TOPE_PCT_ASIG`; 50 % en la actualización, `RETIRO_TOPE_PCT_ACT`), se aplica `ops.sp_retiro` dentro de la corrida. Si alguno lo supera, no se aplica nada y se manda el correo de hallazgos.
2. **Cierra** (`ops.sp_retiro_cerrar`), con la corrida ya en OK: escribe los archivos, arma el ZIP y manda el correo único de devolución. También ejecuta el script `RETIRO` en CYBER (`dmstatus = 'R'`, `RETIRO_CYBER_AUTOMATICO`). Ya no se genera `MX_G1MCT_DVBJIG_*` para `Cyber_00`: AEM toma las cuentas retiradas del día de su vista `aem.RETIROS_HOY`. Cada paso queda en la bitácora y solo corre una vez; si uno falla, llega el correo de hallazgos y se repite a mano con el mismo procedimiento.

El retiro por solicitud también se cierra solo al confirmarlo. Lo que ya se escribió en CYBER no se revierte con el retroceso.

# Correo de hallazgos

`mail.sp_hallazgo` manda la plantilla `HALLAZGO_486` **solo al equipo de asignaciones** (lista `ASIGNACIONES_486`) cuando el proceso automático encuentra algo que no puede resolver solo:

| Hallazgo | Cuándo |
|---|---|
| Retiro detenido: supera el tope | La devolución de un segmento supera el 50 % de sus cuentas en el DAT |
| Retiro con pasos pendientes | Falló escribir los archivos o el ZIP o el correo o el retiro en CYBER |
| Arribo de correos / teléfonos a CYBER con error | CYBER rechazó el arribo automático |
| Vistas de usuarios sin actualizar / con avisos | Falló la bajada de CYBER (los usuarios se quedan con lo último que bajó), o el equipo pidió en `cfg.VISTA_COLUMNA` un campo que no existe |
| Actualización en CYBER con error | Oracle rechazó un script `ACT_*` |
| Pagos que no subieron a CYBER | A la hora límite (17:00) hay pagos del SCBPAG que no están en CYBER |
| Blanqueo de status con error | Falló bajar los status o ejecutar el blanqueo |
| No se pudieron escribir los archivos | Falló escribir en `RUTA_SALIDA` |

El correo dice qué pasó, trae una tabla con el detalle (por ejemplo, cada segmento con sus cuentas, las que se iban a retirar y el porcentaje) y la instrucción exacta para resolverlo. El mismo hallazgo no se repite en la misma corrida y queda registrado en la bitácora (paso `HALLAZGO`).

Al exportar con `@zip = 'RETIROS'` los archivos van en `RETIROS_PAG_486_<fecha><hora>.zip`, con contraseña, en la misma carpeta de la corrida, y con `@enviar_zip = 1` sale el **correo único de devolución**: Operación con el ZIP y AEM en copia oculta sin el ZIP.

# Teléfonos

Reglas de `telbnx.prg`, que siguen el procedimiento `G4_025_TELEFONOS`:

1. De TEL1 a TEL16 de cada cuenta se quitan espacios y símbolos y se toman los últimos 10 dígitos.
2. Se descartan: menos de 10 dígitos, con letras, los que empiezan con 0 y los números basura (`TEL_INVALIDOS`: 1000000000, 9999999999, 0999999999, 1111111111, 4444444444, 5555555555, 5000000000).
3. Lista negra y teléfonos del banco (exclusiones sin cuenta) se quitan.
4. Un teléfono por cuenta: si se repite, gana el primero de TEL1 a TEL16.
5. Quejas: teléfono dado de baja para esa cuenta, migrado o leído de CYBER en la misma corrida.
6. Lada de 2 dígitos para 33, 55, 56 y 81; de 3 para las demás. Con lada, serie y número se busca en el plan de numeración:
   - **Celular:** área 044 si la lada es 55 o 56, 045 en las demás; 10 dígitos; tipo 5.
   - **Fijo:** área 01 + lada; 8 o 7 dígitos; tipo 1 (TEL1), 2 (TEL2) o 4 (resto).
   - **No está en el plan:** sale como fijo con lada 01, como lo manda Fox (`TEL_EXIGIR_PNM = 0`). Con `TEL_EXIGIR_PNM = 1` se descarta y va al gescar de teléfono erróneo.
7. **Lada válida:** el área y la longitud del número deben estar en `cfg.PHNVAL`, la copia estática de la tabla `PHNVAL` de CYBER con las ladas que admite el cargador. Lo que no está ahí no va al SCBTEL ni a la remesa, y queda contado en la bitácora (`TELEFONOS`: "lada no válida (PHNVAL)"). La copia la renueva el job **Banbaj 486 ladas** el día 1 de cada mes (`ops.sp_phnval_actualizar`). Si la tabla de CYBER llega vacía o cortada (menos de `LADAS_MIN_FILAS` renglones), la copia no se toca y llega un hallazgo. Parámetro `TEL_VALIDAR_LADA`.

Salen en SCBTEL (ancho fijo) y en sub_mst (CUENTA|AREA|TELEFONO|TIPOTEL). En CYBER, `RCVRY.JSP_TEL_REMESA_486_BANBAJ` inserta los teléfonos nuevos (los que dejó el arribo del SCBTEL en `PHONE_G1`), inactiva los activos que no vienen en la remesa y activa los de la remesa que estaban inactivos. Respeta los gestores de queja (`HOMS`, `HPHPI`, `BLACK`, `ZZZTE`): esos no se tocan. El orden es el del equipo: primero la depuración (la remesa debe tener los mismos renglones que nuestro archivo de teléfonos) y después se sube el SCBTEL, que deja activos nuestros teléfonos, también los nuevos. Ver el diagrama 05. El script `TEL_BORRA` también inserta el renglón del día en `RCVRY.JSP_VALIDADOR_TELEFONOS` con el total enviado, y el procedimiento lo completa (diferencia contra lo cargado, activados, inactivados y nuevos).

# Exclusiones

Todas viven en `cfg.EXCLUSION`, con tipo, valor, requerimiento (OS), fecha, si está activa y origen.

| Tipo | Valor | Efecto |
|---|---|---|
| CUENTA | crédito | La cuenta no se da de alta (`exc486`) |
| TELEFONO sin cuenta | teléfono de 10 dígitos | Lista negra o teléfono del banco: nunca sale |
| TELEFONO con cuenta | teléfono + cuenta | Queja: no sale para esa cuenta |
| DIRECCION | cuenta + DIRECC1 | Se borra la dirección (`dirmal`) |
| CORREO | correo + cuenta | No sale en sub_mail (`EMAILMALO`) |

**Lista negra:** columnas TEL, FE\_AGRE, OS y SOLICITUD (como `BLACKLIST_486.DBF`) más STATUS. STATUS **X** excluye; **vacío** no excluye, y si el teléfono estaba activo se desactiva. Un archivo sin columna STATUS cuenta todo como X. Se carga con `cfg.sp_exclusion_cargar`.

# Etiquetas

- **Etiquetado del DAT:** `ops.sp_etiquetar_campo` cambia cualquier campo de etiqueta del DAT con un CSV FOLIO,ETIQUETA (o por cuenta). Acepta el nombre de columna de Operación. Genera su propio SCBSDOS.
- **Etiquetas por cuenta** (`cfg.ETIQUETA`): ETI, DM1 y STATUS, que salen en campos del SCBSDOS (DMP2, DMP1, U1USO4).
- **ETIQUETA6:** sale de la base maestra y va en U1EXT2 del SCBSDOS. Vale `REE` si en TDC `ENFOQUE_PLAN DE PAGOS` dice "APLICA PLAN DE PAGOS" (catálogo `ETIQUETA6_TDC`) o si en Consumo `ENFOQUE_REESTRUCTURA` dice "APLICA RESTRUCTURA" (catálogo `ETIQUETA6_CONSUMO`); si no, queda vacía. Se recalcula en cada asignación, también en las cuentas que ya estaban. Hipotecario no tiene regla todavía.
- **Blanqueo de ETIQUETA6:** el REE se quita si la cuenta llega en la base maestra sin la leyenda (tipo `BASE`) o si el tramo de los saldos (`SEG`, la ETIQUETA3 de Operación) ya no es elegible (tipo `TRAMO`; catálogos `ETIQUETA6_SEG_TDC`: VEN2 y VEN3, y `ETIQUETA6_SEG_CONSUMO`: 1-29 a 90+). Lo hace `ops.sp_etiqueta6_blanqueo` en la actualización (sube a CYBER en `ACT_PVS_REE`) y en la asignación (va en el SCBSDOS); el registro queda en `ops.ETIQUETA6_BLANQUEO`. Parámetro `ETIQUETA6_BLANQUEO`.

## Usuarios externos: AEM y MIS

AEM y MIS no reciben archivos: consultan directo su esquema en SQL Server, con su login.

- **Qué ven:** `aem.DAT_486` con el mapeo de AEM, más `aem.RETIROS_HOY` (las cuentas retiradas hoy en la actualización y en la asignación), y `mis.DAT_486`.
- **Quién decide las columnas:** el equipo de asignaciones, en `cfg.VISTA_COLUMNA`. Cada columna sale del DAT, de CYBER, de la base maestra o es un valor fijo. Los textos van recortados.
- **Cuándo se actualiza:**
  - al terminar OK la actualización (después de los scripts de saldos en CYBER);
  - al terminar OK la asignación;
  - otra vez cuando suben los saldos, para que las cuentas nuevas traigan ESTATUS y ABAN_SR de CYBER;
  - otra vez después de la actualización cada vez que algo cambia: los scripts de saldos en CYBER corridos a mano, un retiro aplicado o cerrado a mano, y el cierre del cuadre de pagos (los pagos del SCBPAG ya en CYBER).

  Los datos de CYBER se leen directo de las tablas, sin ejecutar ningún store: ESTATUS de `DELQMST` y ABAN_SR de `RPT_DAT_486_1`, tal como la deja la última corrida de `PROC_DAT_486` en CYBER.
- **Si algo falla:** la corrida no cambia de estatus; los usuarios se quedan con lo último y llega un hallazgo.

Detalle: *Flujo y diagramas*, sección 10. Se apaga con `VISTAS_USUARIO = 0`.

# Archivos y scripts que se generan

## Dónde quedan los archivos

Todo lo escribe `ops.sp_exportar_salidas`, con la cuenta del servicio de SQL Server. Las rutas `C:\` son del **servidor de SQL Server**, no de la PC de quien ejecuta.

| Qué | Ruta | Parámetro o dónde se cambia |
|---|---|---|
| **Entrada.** Bases maestras y archivos de actualización del banco | `C:\Confidencial\BANBAJ\486\ENTRADAS\<año>\<mes>\<día>\` (= `C:\Confidencial\BANBAJ\486\ENTRADAS\2026\noviembre\26\`). Mes en español y minúsculas, día con dos dígitos. Asignación: `BASE MAESTRA_TARJETA*.csv`, `BASE MAESTRA_CONSUMO*.csv`, `BASE MAESTRA_HIPOTECARIO*.csv`. Actualización: `SERTEC_Saldos_tdc*.txt`, `SERTEC_Saldos_Cons*.txt`, `SERTEC_Saldos_Hip*.txt` (apagado), `SERTEC_Pagos*.txt` | `cfg.ARCHIVO.RUTA` y `PATRON_NOMBRE` |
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
| Asignación | `SCBSDOS.TXT`, `SCBTEL.TXT`, `sub_mst.TXT`, `sub_mail.TXT`, `SCBACTH_486NU.TXT`, `SCBACTH_486REA.TXT`, `SCBACTH_SINTEL.TXT` y `SCBACTH_TELERR.TXT` (al subir los saldos) y `DAT486_<aaaammdd>.txt` (el DAT actualizado) |
| Actualización | `SCBPAG.TXT`, `DAT486_<aaaammdd>.txt` (el DAT actualizado) y en `cyber\` los scripts `ACT_SALDOS`, `ACT_VENCIDO`, `ACT_PAGMIN` y `ACT_PVS_REE` (este último lleva también el blanqueo de ETIQUETA6) |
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

Los archivos planos de ancho fijo (TXT) quedan todos en la carpeta de su corrida, `C:\Confidencial\BANBAJ\486\SALIDAS\<aaaammdd>_corrida<id>\`:

| Archivo TXT | Qué es | Lo genera | Ruta de ejemplo |
|---|---|---|---|
| `SCBSDOS.TXT` | Cuentas del DAT para CYBER | Asignación y etiquetado | `C:\Confidencial\BANBAJ\486\SALIDAS\20261103_corrida125\SCBSDOS.TXT` |
| `SCBTEL.TXT` | Teléfonos | Asignación | `C:\Confidencial\BANBAJ\486\SALIDAS\20261103_corrida125\SCBTEL.TXT` |
| `SCBACTH_486NU.TXT` | Gescar de cuentas nuevas | Asignación | `C:\Confidencial\BANBAJ\486\SALIDAS\20261103_corrida125\SCBACTH_486NU.TXT` |
| `SCBACTH_486REA.TXT` | Gescar de cuentas reasignadas | Asignación | `C:\Confidencial\BANBAJ\486\SALIDAS\20261103_corrida125\SCBACTH_486REA.TXT` |
| `SCBACTH_TELERR.TXT` | Gescar de teléfonos erróneos que no suben a CYBER, solo los nuevos de cada cuenta: `TELEFONO ERRONEO NO SUBE AL SISTEMA (últimos 4)` (`ops.TELEFONO_ERRONEO`) | La asignación; se escribe al subir los saldos | `C:\Confidencial\BANBAJ\486\SALIDAS\20261103_corrida125\SCBACTH_TELERR.TXT` |
| `SCBACTH_SINTEL.TXT` | Gescar de cuentas nuevas y reasignadas sin teléfono en nuestro archivo | La asignación; se escribe solo al subir los saldos (o `ops.sp_arribo_gescar_sintel` a mano) | `C:\Confidencial\BANBAJ\486\SALIDAS\20261103_corrida125\SCBACTH_SINTEL.TXT` |
| `SCBACTH_486.TXT` | Gescar de retiro | Retiro (`ops.sp_retiro`) | `C:\Confidencial\BANBAJ\486\SALIDAS\20261103_corrida125\SCBACTH_486.TXT` |
| `SCBPAG.TXT` | Arribo de pagos | Actualización | `C:\Confidencial\BANBAJ\486\SALIDAS\20261103_corrida124\SCBPAG.TXT` |
| `sub_mst.TXT`, `sub_mail.TXT` | Remesas de teléfonos y correos (separadas por `\|`) | Asignación | misma carpeta |
| `DAT486_<aaaammdd>.txt` | El DAT completo ya actualizado (todas sus columnas, separadas por `\|`, con encabezado). No se sube a CYBER | Al terminar la actualización y cada asignación | `C:\Confidencial\BANBAJ\486\SALIDAS\20261103_corrida125\DAT486_20261103.txt` |

Cada corrida tiene su propia carpeta, así que un SCBSDOS de la asignación y otro de un etiquetado del mismo día no se pisan. Los archivos se escriben cuando se corre `EXEC ops.sp_exportar_salidas <id corrida>;`, no antes: hasta entonces solo están en la base (`ops.SALIDA_LINEA`).

Ejemplo de una asignación del 3 de noviembre, corrida 125:

```
C:\Confidencial\BANBAJ\486\SALIDAS\
└── 20261103_corrida125\
    ├── SCBSDOS.TXT
    ├── SCBTEL.TXT
    ├── sub_mst.TXT
    ├── sub_mail.TXT
    ├── SCBACTH_486NU.TXT
    ├── SCBACTH_486REA.TXT
    ├── DAT486_20261103.txt
    ├── RETIROS_PAG_486_11032026093015.zip   (si hubo retiro)
    └── cyber\
        ├── TEL_BORRA.sql
        ├── TEL_ACTUALIZA.sql
        ├── MAIL_ACTIVA_BANDERA.sql
        ├── MAIL_BORRA.sql
        ├── MAIL_ACTUALIZA.sql
        └── MAIL_INACTIVA_BANDERA.sql
```

Si el equipo que arriba no entra al disco `C:` del servidor, hay dos opciones: compartir `C:\Confidencial\BANBAJ\486\SALIDAS\` en la red, o cambiar `RUTA_SALIDA` a una carpeta de red (por ejemplo, una carpeta en `\\192.168.50.13\q\`). La cuenta del servicio de SQL Server necesita permiso de escritura ahí.

```sql
USE [BNABAJ_486];
UPDATE cfg.PARAMETRO SET VALOR = N'\\192.168.50.13\q\BANBAJ\486\SALIDA\' WHERE CLIENTE = '486' AND CLAVE = 'RUTA_SALIDA';
EXEC ops.sp_exportar_salidas @id, @carpeta = N'D:\otra\carpeta\';   -- solo para una vez
```

## Qué se genera

Las salidas se definen en `cfg.SALIDA_ARCHIVO` (archivo, proceso, origen, nombre, separador) y `cfg.SALIDA` (campos, ancho y formato). Cada corrida guarda sus líneas en `ops.SALIDA_LINEA` y sus scripts en `ops.CYBER_SCRIPT`. `ops.sp_exportar_salidas` los escribe a disco en `RUTA_SALIDA\<aaaammdd>_corrida<id>\` (planos en la raíz, scripts en `cyber\`).

| Proceso | Archivo | Contenido |
|---|---|---|
| ASIG | SCBSDOS.TXT | Cuentas del DAT para CYBER |
| ASIG | SCBTEL.TXT | Teléfonos de ancho fijo |
| ASIG | sub_mst.TXT | Teléfonos para la remesa de CYBER |
| ASIG | sub_mail.TXT | Correos para la remesa de CYBER |
| ASIG | SCBACTH_486NU.TXT / SCBACTH_486REA.TXT | Gescar de nuevas y reasignadas |
| ASIG y ACT | DAT486_<aaaammdd>.txt | El DAT completo ya actualizado, delimitado por `\|` con encabezado (`DAT_TXT_ASIG`, `DAT_TXT_ACT`). Sus líneas solo se guardan de la última corrida (`SALIDAS_SOLO_ULTIMA`) |
| ACT | SCBPAG.TXT | Arribo de pagos, por CUENTA2 (486-folio) |
| ACT | scripts ACT_SALDOS, ACT_VENCIDO, ACT_PAGMIN, ACT_PVS_REE | Saldos y PVS/REE en CYBER |
| RETIRO | SCBACTH_486.TXT, RETIROS_486_<fecha>.csv | Gescar de retiro y folios retirados |
| ETI | SCBSDOS.TXT | SCBSDOS de etiquetado |
| RETIRO | RETIROS_PAG_486_<fecha><hora>.zip | ZIP con contraseña de los retiros (en la misma carpeta) |

# Correos

![Correos](flujo/img/07_correos.png)

Se mandan con `mail.sp_enviar` usando plantillas de `mail.PLANTILLA` y listas de `mail.DESTINATARIO`. Para cambiar destinatarios no hay que tocar código.

| Plantilla | Cuándo | A quién |
|---|---|---|
| INICIO_ASIG_486 | Al iniciar la asignación (automático) | Operación |
| CONFIRMACION_ASIG_486 | Fin de asignación, después del arribo (`sp_avisar`) | Operación |
| ALERTA_NUEVAS_486 | Más de 100 cuentas nuevas | AEM |
| DEVOLUCION_486 | Devolución (asignación, actualización o solicitud) | Operación, con el ZIP |
| DEVOLUCION_486_AEM | La misma devolución | AEM en copia oculta, sin ZIP |
| ALERTA_SDO_ACT_CONS_486 | Consumo con saldo menor o igual a cero en la base | Operación |
| PAGOS_NEGATIVOS_486 | Llegaron pagos negativos | Equipo de asignaciones |
| MAESTRA_NUMEROS_EXCEL_486 | Excel cortó números en la base maestra | Equipo de asignaciones |
| ARCHIVOS_LISTOS_486 | En cuanto se escriben los planos que se suben a CYBER (asignación, actualización, retiro, etiquetado y SCBACTH_SINTEL): carpeta, archivos con sus líneas y qué sigue (`ops.sp_aviso_archivos`) | Equipo de asignaciones |
| HALLAZGO_486 | Retiro que supera el tope, pagos que no subieron y cualquier paso automático con error (`mail.sp_hallazgo`) | Equipo de asignaciones |

# Respaldo y retroceso

- Antes de tocar el DAT, cada corrida guarda una foto completa del DAT y el último folio. Se conservan las últimas 15 (`RESPALDOS_A_CONSERVAR`).
- De cada base maestra se guardan dos versiones por segmento: la vigente y la anterior (`dat.v_BASE_VIGENTE`).
- **Retroceso automático:** si una corrida falla, se revierte sola y queda marcada (`REVERTIDA_AUTO = 1`) conservando su estatus de error, para que el job no la reintente en bucle. Si el retroceso no se puede hacer, llega un `HALLAZGO_486`.
- **Una corrida a la vez:** la asignación, la actualización, el retiro por solicitud y el etiquetado no corren al mismo tiempo, porque todos modifican el DAT y un retroceso borraría lo que hizo el otro.
- **Retroceso manual:** `ops.sp_revertir_corrida @id, @confirmar = 1` regresa el DAT, el histórico, los pagos, el consecutivo y la base maestra vigente. Solo la corrida más reciente.
- Lo que ya se arribó a CYBER no se revierte.

# Tablas principales

| Tabla | Para qué |
|---|---|
| `dat.DAT_486` | Cuentas activas del 486 (70 campos) |
| `dat.HISTORIA_FOLIO` | Cada periodo de cada cuenta: folio, cuenta en CYBER, alta, baja, motivo y foto al darse de baja |
| `dat.FOLIO_CONSECUTIVO` | Último folio usado |
| `dat.PAGO_ARRIBADO` | Pagos ya arribados (para no repetirlos) |
| `dat.BASE_RECIBIDA` / `_ARCHIVO` | Bases maestras completas (vigente y anterior por segmento) |
| `cfg.ARCHIVO`, `cfg.ARCHIVO_COLUMNA` | Archivos de entrada (ruta, patrón de nombre, tabla de paso) y el encabezado de cada campo: el layout que edita el equipo |
| `cfg.LAYOUT_HISTORIAL` | Quién cambió el layout, cuándo y de qué a qué |
| `cfg.CATALOGO`, `cfg.CATALOGO_DEF` | Catálogos estáticos de etiquetado (estatus, tramo, cartera, tipo de crédito, enfoque, cosecha) |
| `cfg.VALIDACION_DATO` | Reglas de datos de la entrada y su tolerancia |
| `ops.VALIDACION_ENTRADA` | Resultado de la validación de la entrada por corrida, archivo y regla |
| `cfg.SALIDA_ARCHIVO`, `cfg.SALIDA` | Archivos de salida y sus campos |
| `cfg.REGLA`, `cfg.HOMOLOGACION` | Validaciones y transformaciones |
| `cfg.PARAMETRO` | Parámetros del cliente |
| `cfg.EXCLUSION`, `cfg.ETIQUETA` | Exclusiones y etiquetas |
| `cfg.PLAN_NUMERACION`, `cfg.TEL_QUEJA_CYBER` | Plan de numeración y quejas leídas de CYBER |
| `cfg.PHNVAL`, `cfg.PHNVAL_CARGA` | Ladas válidas (copia mensual de PHNVAL de CYBER) y el historial de sus actualizaciones |
| `cfg.CREDENCIAL` | Usuario y contraseña de Oracle y del ZIP, cifrados |
| `ops.CORRIDA`, `ops.BITACORA` | Corridas y su bitácora paso a paso |
| `ops.DEVOLUCION`, `ops.RECHAZO` | Cuentas a retirar y registros rechazados |
| `ops.TELEFONO`, `ops.CORREO` | Teléfonos y correos generados por corrida |
| `ops.SALIDA_LINEA`, `ops.CYBER_SCRIPT` | Líneas de archivos y sentencias de scripts por corrida |

# Procedimientos que se usan a mano

| Procedimiento | Para qué |
|---|---|
| `ops.sp_diario_486` | Correr el día (lo hace el job) |
| `ops.sp_actualizacion_486`, `ops.sp_asignacion_486` | Correr un proceso a mano |
| `ops.sp_retiro` | Aplicar las devoluciones de una corrida (lo hace solo el retiro automático) |
| `ops.sp_act_cyber` | Ejecutar en CYBER los scripts de la actualización (lo hace el job) |
| `ops.sp_blanqueo_automatico` | Blanqueo de status (lo hace el job; `@forzar = 1` para repetir) |
| `ops.sp_cuadre_automatico` | Cuadre de pagos contra CYBER (lo hace el job) |
| `ops.sp_retiro_cerrar` | Archivos, ZIP y correo, y retiro en CYBER; repite lo que falló |
| `mail.sp_hallazgo` | Correo de hallazgos al equipo de asignaciones |
| `ops.sp_retiro_solicitud` | Retiro por solicitud del banco |
| `ops.sp_exportar_salidas` | Escribir archivos y scripts; ZIP y correo de devolución |
| `ops.sp_marcar_arribo` | Horas de solicitud, autorización y fin del arribo |
| `ops.sp_avisar` | Correo de fin de asignación |
| `ops.sp_etiquetar_campo` | Etiquetado del DAT |
| `ops.sp_regenerar_scbsdos` | SCBSDOS fuera de proceso |
| `ops.sp_bajar_cyber` | Status (blanqueo), correos, teléfonos y pagos desde CYBER |
| `ops.sp_arribo_automatico` | Revisa si ya subieron SCBSDOS y SCBTEL y arriba correos y teléfonos (lo hace el job) |
| `ops.sp_arribar_cyber` | Arribar a mano correos o teléfonos de una asignación (`@solo_mostrar = 1` para ver los bloques) |
| `cfg.sp_exclusion_cargar` | Lista negra y otras exclusiones |
| `ops.sp_revertir_corrida` | Retroceso manual |
| `ops.sp_migrar_486` | Migración desde FoxPro (una sola vez) |

Todos los que cambian datos tienen modo de revisión (`@confirmar = 0` o `@solo_mostrar = 1`).

# Parámetros principales

| Parámetro | Valor | Qué controla |
|---|---|---|
| RUTA\_SALIDA | `C:\Confidencial\BANBAJ\486\SALIDAS\` | Dónde se escribe todo: archivos, scripts y ZIP (carpeta de cada corrida) |
| ASIG\_REQUIERE\_ACT | 1 | La asignación exige la actualización OK del día |
| VALIDAR\_LAYOUT | 1 | Si falta cualquier campo del layout en un archivo, se detiene y se avisa |
| VALIDAR\_DATOS | 1 | Revisa los datos con `cfg.VALIDACION_DATO`; si una regla supera su tolerancia, se detiene y se avisa |
| ALERTA\_NUEVAS | 100 | Umbral del correo de nuevas |
| NEGATIVO\_MODO | CERO | Importes negativos suben en cero |
| RETROCESO\_AUTOMATICO | 1 | Revertir sola una corrida que falla |
| RESPALDOS\_A\_CONSERVAR | 15 | Respaldos del DAT |
| TEL\_EXIGIR\_PNM | 1 | Descartar teléfonos fuera del plan de numeración |
| TEL\_VALIDAR\_LADA | 1 | Descartar teléfonos cuya lada y longitud no están en `cfg.PHNVAL` |
| TELBAJ\_GRUPO | 1 | Grupo del 486 en telbaj |
| PERFIL\_DBMAIL | asig.486.cdmx | Perfil de correo |
| ARRIBO\_MIN\_PCT | 95 | Porcentaje de lo pendiente que ya debe estar en CYBER para dar por subido un archivo |
| CYBER\_COLUMNA\_DOMICILIO | DMADDR1 | Domicilio en `DELQMST` para detectar el SCBSDOS |
| RETIRO\_AUTOMATICO | 1 | Aplicar solas las devoluciones en el DAT (dentro del tope) |
| RETIRO\_TOPE\_PCT\_ASIG / \_ACT | 50 / 50 | Tope por segmento para aplicar el retiro solo |
| EXPORTAR\_AUTOMATICO, AVISO\_ARCHIVOS, RETIRO\_AUTOMATICO, CUADRE\_AUTOMATICO | 1 | Archivos, aviso, retiro en el DAT y cuadre automáticos |
| ARRIBO\_AUTOMATICO, ACT\_CYBER\_AUTOMATICO, RETIRO\_CYBER\_AUTOMATICO, BLANQUEO\_AUTOMATICO, CONFIRMACION\_AUTOMATICA | 1 | Depuraciones y escrituras en CYBER automáticas (0 = a mano) |
| CUADRE\_PAGOS\_HORA\_LIMITE | 17:00 | Hora a la que el cuadre avisa lo que no subió |
| CYBER\_REMESA\_TEL\_COLUMNAS / \_MAIL\_COLUMNAS | CUENTA,AREA,TELEFONO,TIPOTEL / CUENTA,CORREO | Columnas de las remesas en CYBER |
| CYBER\_SENTENCIAS\_POR\_BLOQUE | 200 | Tamaño de cada bloque PL/SQL |

# Seguridad

- Las contraseñas de Oracle y del ZIP se guardan cifradas (certificado y llave AES-256 de la base). La vista de captura nunca las muestra y solo los procesos las leen.
- Los archivos de los clientes no se guardan en repositorios. Las tablas de paso de la migración se borran al terminar.
- Accesos por niveles (CONSULTA, OPERADOR, ADMIN) con `sql/instalacion/04_accesos_remotos.sql`. Ningún nivel fuera de ADMIN puede leer las credenciales.
- Las pruebas automáticas del repo usan datos ficticios.

# Dónde ver qué pasó

```sql
USE [BNABAJ_486];
SELECT TOP 10 ID_CORRIDA, PROCESO, FECHA_PROCESO, ESTATUS, MENSAJE FROM ops.CORRIDA ORDER BY ID_CORRIDA DESC;
SELECT PASO, ESTATUS, REGISTROS, MENSAJE FROM ops.BITACORA WHERE ID_CORRIDA = @id ORDER BY ID;
SELECT * FROM ops.DEVOLUCION WHERE ID_CORRIDA = @id;
SELECT * FROM ops.RECHAZO WHERE ID_CORRIDA = @id;
SELECT * FROM ops.v_TIEMPOS_CORRIDA WHERE ID_CORRIDA = @id;
```
