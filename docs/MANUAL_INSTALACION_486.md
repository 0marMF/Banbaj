# Manual de migración e instalación Banbaj 486

Versión actual de `main`

## Qué es Banbaj 486

Banbaj sustituye los programas de Visual FoxPro del cliente 486 (Banco Bajío) por una base de SQL Server. En producción todo corre dentro de SQL Server: carga de archivos, reglas, archivos planos para CYBER, correos, consultas a CYBER y migración. No hay Python ni otro lenguaje en la operación.

| Antes (FoxPro) | Ahora (SQL Server) |
| --- | --- |
| `paso.prg`, `asig_bases.prg`, macro `ASIG_486.xlsm` | `ops.sp_asignacion_486` (la base maestra llega directo como CSV) |
| `saldos.prg`, `pagos.prg`, `estructura.prg` | `ops.sp_actualizacion_486` |
| `prog15.prg`, `devfianey.prg` | `ops.sp_retiro`, `ops.sp_retiro_solicitud`, `ops.sp_aviso_devolucion` |
| `asi486.prg`, `telbnx.prg`, `ges*.prg`, `email.prg` | Salidas por catálogo + `ops.sp_exportar_salidas` |
| `status.prg`, `cyadd.sql`, `BAJ.sql` (sqlplus) | `ops.sp_bajar_cyber` por servidor vinculado a Oracle |
| DAT.DBF, TAB7, historia, PAGTOT, etiquetas | Tablas `dat.*`, `cfg.*` |
| Correos CDO con "¿Deseas enviar…?" | `mail.PLANTILLA` + Database Mail |

El flujo diario es de lunes a viernes: primero llega la actualización de saldos y pagos; la asignación puede llegar o no, y siempre llega después. El arribo a CYBER sigue siendo manual: Banbaj deja los archivos y scripts, y la persona de asignaciones los sube.

El código está en el repositorio privado `0marMF/Banbaj`: carpeta `sql/` (objetos en orden), `cyber/486/` (guías y el programa de exportación de FoxPro) y `docs/` (correos, pendientes y equivalencias).

## Requisitos del servidor

Todo se instala en un solo servidor Windows con SQL Server. Los archivos de salida, el ZIP y el correo dependen de que las rutas `C:\` sean las de esa misma máquina.

| Requisito | Para qué | Quién |
| --- | --- | --- |
| SQL Server 2017 o superior, edición Standard o Enterprise (no Express) | Base, SQL Server Agent (job diario) y Database Mail | Administrador |
| Cliente de Oracle de 64 bits con el proveedor OLE DB `OraOLEDB.Oracle`, con "Allow inprocess" activado en SSMS (Server Objects → Linked Servers → Providers) | Consultar CYBER (status, correos, teléfonos, pagos) | Administrador |
| 7-Zip en `C:\Program Files\7-Zip\7z.exe` | ZIP con contraseña de retiros | Administrador |
| Servidor SMTP alcanzable (hoy los .prg usan `192.168.50.7`, puerto 25) | Database Mail | Infraestructura |
| Carpeta de entrada `C:\Confidencial\BANBAJ\486\ENTRADAS\` (antes la unidad `Q:`) | Leer `C:\Confidencial\BANBAJ\486\ENTRADAS\aaaa\mes\dd\` (en `Q:` ya no se escribe nada) | Infraestructura |
| Usuario y contraseña de Oracle (CYBER) | Servidor vinculado | Dueño de CYBER |
| Visual FoxPro en una máquina con acceso a `O:\` | Solo para exportar los DBF una vez (migración) | Asignaciones |

**Permisos de la cuenta del servicio de SQL Server:**

- Lectura en `C:\Confidencial\BANBAJ\486\ENTRADAS\` (archivos del banco).
- Escritura en `C:\Confidencial\BANBAJ\486\SALIDAS\` (archivos planos, scripts y ZIP de retiros, todo en la carpeta de cada corrida).
- Lectura en la carpeta de la migración (`C:\MIGRA486\`), solo el día de la migración.

La cuenta del servicio no ve unidades mapeadas como `Q:`: por eso las rutas ya vienen configuradas con la ruta UNC `\\192.168.50.13\q`.

## Instalación de la base

La base se crea vacía y se llena corriendo los archivos de `sql/` en orden alfabético. Todos se pueden volver a correr: crean lo que falta y actualizan los procedimientos.

1. Crear la base: `CREATE DATABASE BNABAJ_486;`. Todos los scripts de `sql/` y `sql/instalacion/03` empiezan con `USE [BNABAJ_486];`, así que se pueden abrir y ejecutar tal cual en SSMS, sin que se vayan a `master`. Si la base lleva otro nombre, hay que cambiar esa primera línea en cada script y `@base` en los scripts 02 y 04.
2. Correr los scripts de `sql/` en este orden:
   - `01_esquemas_tablas.sql`, `02_catalogos.sql`, `03_correo.sql`, `05_tabla_dat_486.sql`
   - `10_funciones.sql`, `12_credenciales.sql` (crea la llave de cifrado de la base)
   - `20_sp_comunes.sql` … `80_sp_migracion.sql`
   - `90_semilla_486.sql` al final (catálogos, reglas, salidas, correos y parámetros del 486)
3. Con `sqlcmd`, usar siempre `-I` y `-f 65001` (los scripts están en UTF-8). En SSMS basta con abrir y ejecutar cada archivo.

```
for %f in (sql\*.sql) do sqlcmd -S <servidor> -d BNABAJ_486 -E -I -b -f 65001 -i "%f"
```

4. Verificar:

```sql
USE [BNABAJ_486];
SELECT COUNT(*) AS PROCEDIMIENTOS FROM sys.procedures;          -- más de 60
SELECT CODIGO, LISTA, PERFIL_DBMAIL FROM mail.PLANTILLA;           -- 8 plantillas, perfil asig.486.cdmx
SELECT CLAVE, VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486';     -- parámetros del 486
```

**Ojo al volver a correr la semilla:** `90_semilla_486.sql` reescribe catálogos y parámetros. La dirección de Oracle regresa a vacío, así que después hay que volver a correr la línea de `CYBER_ORACLE_ORIGEN` de `sql/instalacion/03_parametros_y_credenciales.sql`. Las rutas de `Q:` ya vienen en la semilla. Las credenciales, el DAT y el histórico no se tocan.

## Configuración del servidor

Cuatro scripts en `sql/instalacion/`, en orden. Los tres primeros no los corre el CI porque tocan el servidor real; el 04 (accesos) sí se prueba con usuarios de SQL.

### 1. Opciones del servidor y correo (`01_configurar_servidor.sql`)

Lo corre un administrador (sysadmin) en `master`. Hace lo siguiente:

- Activa `Ole Automation Procedures` (escritura de archivos), `xp_cmdshell` (7-Zip) y `Database Mail XPs`.
- Crea la cuenta y el perfil **asig.486.cdmx**: SMTP 192.168.50.7, puerto 25, remitente asig.486.cdmx@sertec.com.mx, nombre "Asignaciones". El perfil queda como principal y público.
- Manda un correo de prueba. Si no llega, revisar `msdb.dbo.sysmail_event_log`.

Antes de correrlo, confirmar con Sistemas el servidor SMTP y si pide usuario. Si pide, agregar `@username` y `@password` en `sysmail_add_account_sp`.

**En una instancia nueva**, antes del script:

1. La edición no puede ser Express: no trae Agente (el job) ni Database Mail. Revisar con `SELECT SERVERPROPERTY('Edition');`.
2. El Agente de SQL Server debe estar en automático y corriendo: Administrador de configuración de SQL Server → Servicios de SQL Server → SQL Server Agent → Propiedades → Modo de inicio **Automático** → Iniciar.
3. Desde el servidor debe haber salida al SMTP. En PowerShell: `Test-NetConnection 192.168.50.7 -Port 25` debe decir `TcpTestSucceeded : True`. Si no, pedir a Sistemas que abra el puerto o que autorice la IP del servidor como relay.
4. Correr el script 01 y revisar que llegue la prueba.
5. Opcional, para que el Agente pueda avisar si el job falla: Agente de SQL Server → Propiedades → Sistema de alertas → Habilitar perfil de correo → `asig.486.cdmx`, y reiniciar el Agente.

Si la prueba no llega:

```sql
SELECT TOP (20) log_date, description FROM msdb.dbo.sysmail_event_log ORDER BY log_id DESC;   -- el error del SMTP
SELECT TOP (20) mailitem_id, sent_status, subject FROM msdb.dbo.sysmail_allitems ORDER BY mailitem_id DESC;
EXEC msdb.dbo.sysmail_help_status_sp;    -- debe decir STARTED; si no: EXEC msdb.dbo.sysmail_start_sp;
```

Si el SMTP pide usuario, TLS u otro puerto (por ejemplo 587):

```sql
EXEC msdb.dbo.sysmail_update_account_sp @account_name = N'asig.486.cdmx', @mailserver_name = N'<servidor>', @port = 587,
     @enable_ssl = 1, @username = N'<usuario>', @password = N'<contraseña>';
```

### Permisos en carpetas de red

Todo lo que lee o escribe archivos (`BULK INSERT`, OLE, 7-Zip) lo hace la **cuenta del servicio de SQL Server**, no el usuario que ejecuta. Necesita:

| Carpeta | Permiso | Para qué |
| --- | --- | --- |
| `C:\Confidencial\BANBAJ\486\ENTRADAS\` | Lectura | Archivos del banco |
| `RUTA_SALIDA` (de fábrica `C:\Confidencial\BANBAJ\486\SALIDAS\`) | Modificar | Archivos planos, scripts y ZIP |

1. Ver qué cuenta usa el servicio:

   ```sql
   SELECT servicename, service_account FROM sys.dm_server_services;
   ```

2. Según lo que salga:
   - **`NT Service\MSSQLSERVER` (u otra cuenta virtual) y el servidor está en dominio:** hacia la red sale como la cuenta de equipo, `DOMINIO\NOMBRE-DEL-SERVIDOR$`. Se le da permiso a esa cuenta.
   - **Sin dominio (grupo de trabajo):** la cuenta virtual no puede entrar a otra máquina. Crear un usuario local con el mismo nombre y contraseña en el servidor de SQL y en el equipo de la carpeta del banco (192.168.50.13), y ponerlo como cuenta del servicio: Administrador de configuración de SQL Server → SQL Server (MSSQLSERVER) → Propiedades → Iniciar sesión → Esta cuenta → reiniciar el servicio. Ese cambio se hace desde el Administrador de configuración, no desde Servicios de Windows, para que se reasignen los permisos internos.
   - **Una cuenta de dominio dedicada** (recomendado si hay dominio): ponerla como cuenta del servicio igual que arriba y darle el permiso a ella.
3. En el equipo de la carpeta (192.168.50.13): clic derecho en `q` → Propiedades → **Compartir** → Uso compartido avanzado → Permisos → agregar la cuenta con **Leer**; y en la pestaña **Seguridad**, la misma cuenta con **Lectura** sobre `CYBER\C_486`. Hacen falta los dos (el más restrictivo gana).
4. Probar desde SQL Server:

   ```sql
   USE [BNABAJ_486];
   EXEC xp_cmdshell 'dir \\192.168.50.13\q\CYBER\C_486';
   ```

   Si dice `Acceso denegado`, falta el permiso de compartir o el de seguridad. Si dice que no encuentra la ruta de red, revisar que el servidor llegue a esa IP.

### 2. Job diario (`02_crear_job_486.sql`)

Crea el job **Banbaj 486 diario** en el Agente de SQL Server, con seis pasos (actualización, cuadre de pagos, asignación, arribo, correos y cierre del día) en la base BNABAJ_486, cada 30 minutos de lunes a viernes entre 07:00 y 22:00. Cada paso revisa qué falta y no repite lo que ya corrió. Si el job ya existía, al volver a correr el script conserva si estaba encendido o apagado. Si la base tiene otro nombre, cambiar `@base` al inicio del script (en los tres jobs). También crea **Banbaj 486 ladas** (día 1 de cada mes), **Banbaj 486 respaldo** (diario 23:00: respaldo completo en `D:\Respaldos_BD_BNBJ\`; la cuenta del servicio de SQL Server necesita Modificar en esa carpeta y en `C:\BANBAJ\486\`), **Banbaj 486 respaldo log** (cada hora, con modelo FULL; ver `sql/instalacion/12_administracion_bd.sql`), **Banbaj 486 administrador BD** (diario 05:00: revisión de la base e índices los domingos) y **Banbaj 486 mantenimiento** (domingos 06:00: retención y prueba de restauración).

### 3. Rutas, Oracle y credenciales (`03_parametros_y_credenciales.sql`)

1. Copiar el script fuera del repo y reemplazar los valores `<<…>>`:
   - origen de Oracle de CYBER (`host:1521/servicio`)
   - usuario y contraseña de Oracle
   - contraseña del ZIP; acepta `{MM}` y `{AAAA}` para el mes y el año
   - usuario y contraseña de SQL Server del **192.168.50.53** (quejas), credencial `CYBER_SQL`
   - usuario y contraseña de SQL Server del **192.168.50.51** (plan de numeración), credencial `PNM_SQL`. Son distintos a los del 50.53; si se dejan vacíos, el vínculo del 50.51 usa los del 50.53
2. Correrlo (ya trae `USE [BNABAJ_486];`). Hace lo siguiente:
   - Guarda las credenciales cifradas.
   - Crea los servidores vinculados `[192.168.50.53]` y `[192.168.50.51]`, cada uno con su credencial, y prueba los dos.
   - Crea el servidor vinculado `[CYBER]` y prueba una bajada de STATUS.
3. Borrar la copia editada. Nunca se sube al repo.

Para cambiar una contraseña después, basta con otro `INSERT` a la vista de captura, que reemplaza la anterior:

```sql
USE [BNABAJ_486];
INSERT INTO cfg.CAPTURA_CREDENCIAL (SISTEMA, USUARIO, CLAVE) VALUES ('CYBER_ORACLE', N'usuario', N'nueva');
SELECT SISTEMA, USUARIO, CLAVE, FE_ACT FROM cfg.CAPTURA_CREDENCIAL;   -- la clave se ve como ********
```

### Parámetros que conviene revisar

| Parámetro (`cfg.PARAMETRO`, cliente 486) | Valor de fábrica | Para qué |
| --- | --- | --- |
| RUTA\_SALIDA | C:\\Confidencial\\BANBAJ\\486\\SALIDAS\\ | Dónde se escriben los planos y scripts |
| RUTA\_7ZIP | C:\\Program Files\\7-Zip\\7z.exe | Ejecutable de 7-Zip |
| CYBER\_LINKED\_SERVER | CYBER | Nombre del servidor vinculado |
| CYBER\_ORACLE\_ORIGEN | (vacío) | Lo llena el script 03 |
| RETROCESO\_AUTOMATICO | 1 | 0 para apagarlo |
| NEGATIVO\_MODO | CERO | Saldos negativos suben como cero |
| ARRIBO\_AUTOMATICO | 1 | Al detectar los saldos (SCBSDOS) el job escribe los gescar de nuevas, reasignadas y sin teléfono y corre la depuración de teléfonos, el SCBTEL y la de correos; al detectar el SCBTEL, la confirmación (0 = a mano) |
| ARCHIVOS\_DESPUES\_SALDOS | GESCAR\_NVA,GESCAR\_REA,GESCAR\_SINTEL | Archivos que no se escriben ni se avisan hasta que suben los saldos (GESCAR\_SINTEL siempre espera, aunque no esté en la lista) |
| ARCHIVOS\_DESPUES\_DEPURACION\_TEL | SCBTEL | Archivos que no se escriben ni se avisan hasta que la depuración de teléfonos queda OK |
| TEL\_VALIDAR\_LADA | 1 | Solo van a CYBER los teléfonos con lada y longitud en `cfg.PHNVAL` |
| CYBER\_TABLA\_LADAS · LADAS\_MIN\_FILAS | RCVRY.PHNVAL · 100 | Tabla de ladas de CYBER que se copia cada mes y mínimo de renglones para aceptarla |
| TEL\_DEPURACION | ACTUAL | ACTUAL = remesa completa, store de hoy y SCBTEL con todos los teléfonos. DIFERENCIA (cuando el DBA instale `RCVRY.JSP_TAB_TEL_DEPURA_486` y `JSP_TELEFONOS_DEPURA_486`) = foto de `PHONE`, la comparación se hace aquí y a CYBER solo sube lo que cambia; el SCBTEL lleva solo los nuevos y sin nuevos no hay SCBTEL |
| CYBER\_PROC\_TEL\_DEPURA | RCVRY.JSP\_TELEFONOS\_DEPURA\_486 | Store de depuración con `TEL_DEPURACION = DIFERENCIA` |
| CYBER\_BANDERA\_TELEFONOS | 416 | Bandera de `RPT_LOG_CYBER_REG` (bitácora en `RPT_LOG_CYBER`) encendida durante la depuración de teléfonos; la misma de correos |
| TEL\_GESTORES\_QUEJA | HOMS,HPHPI,BLACK,ZZZTE | Con `DIFERENCIA`, sus teléfonos no se inactivan ni se activan |
| TEL\_DEPURA\_MAX\_INACTIVAR\_PCT | 30 | Con `DIFERENCIA`, si se inactivaría más de este % de los activos, no se toca CYBER y llega un hallazgo |
| VISTAS\_USUARIO | 1 | Al terminar la actualización y la asignación, y cuando suben los saldos: baja de CYBER los campos de las vistas (ESTATUS de `DELQMST`, ABAN_SR de `RPT_DAT_486_1`; sin ejecutar ningún store) y arma la tabla de cada usuario (AEM, MIS). 0 = no se actualizan |
| — | — | Los campos de CYBER de las vistas están en `cfg.CYBER_CAMPO` (columna de `DELQMST`, `UDA1` o `RPT_DAT_486_1`) |
| CYBER\_HOSTUP\_EXPR | to\_char(DMHOSTUP, 'YYYYMMDD') | Validación de saldos del equipo: fecha de `DMHOSTUP` que se baja por cuenta y se compara con las cuentas del SCBSDOS de cada asignación. Si `DMHOSTUP` no es DATE, ajustarla; vacío = se detecta por lo pendiente |
| ARRIBO\_SDOS\_MIN\_PCT | 100 | % de las cuentas del SCBSDOS de la asignación que deben tener `DMHOSTUP` del día (100 = todas) |
| ARRIBO\_MIN\_PCT | 95 | Porcentaje de lo pendiente al terminar la asignación que ya debe estar en CYBER para dar por subido el SCBSDOS o el SCBTEL |
| CYBER\_COLUMNA\_DOMICILIO | DMADDR1 | Columna de `DELQMST` con el domicilio del SCBSDOS; sirve para detectar el SCBSDOS aunque no haya cuentas nuevas (vacío = no se compara) |
| RETIRO\_AUTOMATICO | 1 | Las devoluciones se aplican solas y se cierran (archivos, ZIP, correo, CYBER) si no superan el tope (0 = manual) |
| RETIRO\_TOPE\_PCT\_ASIG / \_ACT | 50 / 50 | Si la devolución de un segmento supera este % de sus cuentas en el DAT, el retiro queda manual y se avisa a asignaciones |
| EXPORTAR\_AUTOMATICO | 1 | Cada corrida escribe sus archivos al terminar |
| AVISO\_ARCHIVOS / ARCHIVOS\_ARRIBO | 1 / SCBSDOS, SCBTEL, gescar, SCBPAG… | Correo ARCHIVOS\_LISTOS\_486 a asignaciones con los planos que se suben a CYBER |
| ACT\_CYBER\_AUTOMATICO | 1 | La actualización ejecuta sus scripts en CYBER (0 = a mano) |
| BLANQUEO\_AUTOMATICO | 1 | Blanqueo de status (días 1 a 10) sin intervención |
| CONFIRMACION\_AUTOMATICA | 1 | Marca el fin del arribo y manda CONFIRMACION\_ASIG\_486 al terminar las depuraciones |
| RETIRO\_CYBER\_AUTOMATICO | 1 | El cierre del retiro ejecuta RETIRO en CYBER (0 = a mano) |
| CUADRE\_AUTOMATICO / CUADRE\_PAGOS\_HORA\_LIMITE | 1 / 17:00 | Cuadre de pagos contra CYBER; a esa hora avisa lo que no subió |
| CYBER\_REMESA\_TEL\_COLUMNAS | CUENTA,AREA,TELEFONO,TIPOTEL | Columnas de `RCVRY.JSP_TAB_TEL_REMESA_486` (como el `.CTL` de sqlldr) |
| CYBER\_REMESA\_MAIL\_COLUMNAS | CUENTA,CORREO | Columnas de `RCVRY.JSP_TAB_MAIL_REMESA_486` |
| CYBER\_SENTENCIAS\_POR\_BLOQUE | 200 | Sentencias por bloque PL/SQL que se mandan a CYBER |
| CYBER\_VALIDADOR\_TELEFONOS | 1 | `TEL_BORRA` crea el renglón del día en `RCVRY.JSP_VALIDADOR_TELEFONOS` |

Cambiar uno: `UPDATE cfg.PARAMETRO SET VALOR = N'…' WHERE CLIENTE = '486' AND CLAVE = '…';`

### Teléfonos: quejas y plan de numeración de CYBER

En cada asignación, antes de armar los teléfonos, `ops.sp_telefonos_refrescar_cyber` trae lo vigente de CYBER, igual que `G4_025_TELEFONOS`:

- **Quejas:** lee `telbaj`, `telbaj1` y `TENOVA1` del grupo 1 por el servidor vinculado `[192.168.50.53]` y toma los últimos 10 dígitos de `telo` y `telpho`. Se guardan en `cfg.TEL_QUEJA_CYBER` y se quitan de esa cuenta, además de las quejas migradas.
- **Plan de numeración:** reemplaza `cfg.PLAN_NUMERACION` con `CYBER.dbo.CAT_PNM`: si la tabla está en esta instancia la lee directo; si no, por el servidor vinculado `[192.168.50.51]` (`PNM_LINKED_SERVER`). Los dos vínculos (50.53 de quejas y 50.51 del plan) se crean con `EXEC cfg.sp_telbaj_conectar;` (script 03) y el plan se puede llenar en cualquier momento con `EXEC ops.sp_telefonos_refrescar_cyber;`.

Si el servidor vinculado o la tabla no están disponibles, deja un aviso en la bitácora (paso `TELEFONOS CYBER`) y sigue con la última lectura.

### Teléfonos: ladas válidas (PHNVAL)

Solo van a CYBER los teléfonos cuya lada (`AREA`) y longitud están en `cfg.PHNVAL`, la copia estática de la tabla `PHNVAL` de CYBER (las ladas que admite el cargador). La semilla la llena la primera vez. Después la renueva el job **Banbaj 486 ladas** (`sql/instalacion/02_crear_job_486.sql`), el día 1 de cada mes a las 06:00, con dos reintentos.

```sql
USE [BNABAJ_486];
EXEC ops.sp_phnval_actualizar;                                   -- a mano
SELECT TOP (5) * FROM cfg.PHNVAL_CARGA ORDER BY ID DESC;         -- historial: OK / ERROR, altas y bajas
SELECT * FROM cfg.PHNVAL WHERE VTARECOD = '0155';                -- una lada
```

El usuario de `CYBER_ORACLE` necesita `SELECT` en la tabla del parámetro `CYBER_TABLA_LADAS` (de fábrica `RCVRY.PHNVAL`; si la tabla está en otro esquema, cámbialo). Si CYBER falla o la tabla llega con menos de `LADAS_MIN_FILAS` renglones, la copia no se toca, el paso del job falla y llega `HALLAZGO_486`.

Reglas:

- El teléfono que no está en ningún rango del plan se descarta.
- Además de 1000000000, 9999999999 y 0999999999, nunca se mandan 1111111111, 4444444444, 5555555555 ni 5000000000.

| Parámetro | Valor de fábrica |
| --- | --- |
| TELBAJ\_LINKED\_SERVER | 192.168.50.53 |
| TELBAJ\_GRUPO | 1 |
| TELBAJ\_TABLAS | cyber.dbo.telbaj,cyber.dbo.telbaj1,tenova.dbo.TENOVA1 |
| PNM\_TABLA | CYBER.dbo.CAT\_PNM |
| TEL\_EXIGIR\_PNM | 1 (0 = como telbnx.prg, fuera del plan sale como fijo) |
| TEL\_INVALIDOS | lista de números que nunca se mandan |

La cuenta del servicio de SQL Server necesita lectura en esas tablas y un mapeo de inicio de sesión en el servidor vinculado. Si en la primera corrida el aviso dice que no pudo leer, revisar eso.

### Permisos en CYBER para el arribo automático

El usuario de Oracle de la credencial `CYBER_ORACLE` necesita, en el esquema `RCVRY`:

| Objeto | Permiso |
| --- | --- |
| `JSP_TAB_TEL_REMESA_486`, `JSP_TAB_TEL_DEPURA_486`, `JSP_TAB_MAIL_REMESA_486` | `TRUNCATE` (dueño o `DROP ANY TABLE`), `INSERT` y `SELECT` (conteo) |
| `PHONE` | `SELECT` (foto para la depuración por diferencia) |
| `ADDRESS` | `INSERT` (correos nuevos) |
| `JSP_VALIDADOR_TELEFONOS` | `INSERT` |
| `RPT_LOG_CYBER_REG`, `RPT_LOG_CYBER` | `UPDATE` / `INSERT` (bandera 416 de correos y teléfonos) |
| `JSP_TEL_REMESA_486_BANBAJ`, `JSP_TELEFONOS_DEPURA_486`, `JSP_CORREOS_486_BANBAJ` | `EXECUTE` |
| `DELQMST` | `SELECT` (detectar el arribo, status) y `UPDATE` (retiro, saldos, vencido, blanqueo) |
| `UDA1` | `UPDATE` (pago mínimo, PVS y REE) |
| `PMTFIL` | `SELECT` (cuadre de pagos) |
| `PHONE_G1`, `PHONE` | `SELECT` (detectar el arribo y bajar los teléfonos) |

Antes de la primera corrida, probar sin escribir con `EXEC ops.sp_arribar_cyber <corrida>, 'TELEFONOS', @solo_mostrar = 1;`.

### Proveedor de Oracle

En SSMS: Objetos de servidor → Servidores vinculados → Proveedores → **OraOLEDB.Oracle** → Propiedades → marcar **Permitir en proceso** (*Allow inprocess*). Sin esto la bajada falla con un error de acceso al proveedor.

> **Si se vuelve a correr `90_semilla_486.sql`**, el origen de Oracle regresa a vacío. Hay que volver a correr la línea de `CYBER_ORACLE_ORIGEN` del script 03. Las rutas de `Q:` y las credenciales no se pierden.

### Conexión desde otras computadoras

Por omisión SQL Server solo acepta conexiones locales. Para trabajar desde SSMS en otra PC de la red:

**1. Activar TCP/IP con puerto fijo** (en el servidor)

1. Abrir **SQL Server Configuration Manager** → Configuración de red de SQL Server → Protocolos de MSSQLSERVER (o de la instancia con nombre).
2. **TCP/IP** → Habilitar.
3. Propiedades de TCP/IP → pestaña Direcciones IP → sección **IPAll**: borrar *Puertos dinámicos TCP* y poner **Puerto TCP = 1433**.
4. Reiniciar el servicio **SQL Server**. Si es instancia con nombre y no se quiere escribir el puerto al conectarse, iniciar también **SQL Server Browser**.

**2. Permitir conexiones remotas**

En SSMS, clic derecho en el servidor → Propiedades → Conexiones → marcar **Permitir conexiones remotas con este servidor**. Viene marcado de fábrica.

**3. Abrir el firewall de Windows** (PowerShell como administrador)

```
New-NetFirewallRule -DisplayName "SQL Server 1433" -Direction Inbound -Protocol TCP -LocalPort 1433 -Action Allow -Profile Domain
New-NetFirewallRule -DisplayName "SQL Browser 1434" -Direction Inbound -Protocol UDP -LocalPort 1434 -Action Allow -Profile Domain   # solo instancia con nombre
```

Si hay un firewall de red entre las PCs y el servidor, pedir a Sistemas que abra el mismo puerto.

**4. Autenticación**

- **Recomendado:** usuarios de Windows del dominio (`DOMINIO\usuario`). No hay contraseñas en SQL.
- **Usuarios de SQL:** solo si no hay dominio. Requieren modo mixto: Propiedades del servidor → Seguridad → **Modo de autenticación de SQL Server y Windows**, y reiniciar el servicio. No usar `sa` para trabajar.

**5. Crear los accesos** (`sql/instalacion/04_accesos_remotos.sql`)

Llenar la lista `@accesos` con cada usuario y su nivel, y correr el script como sysadmin. Se puede volver a correr para agregar gente.

| Nivel | Qué puede hacer | Para quién |
| --- | --- | --- |
| CONSULTA | Leer DAT, histórico, corridas y bitácora | Supervisión, MIS |
| OPERADOR | Correr todos los procesos (es db\_owner de la base), bajar de CYBER, mandar correos | Equipo de asignaciones |
| ADMIN | Todo, incluida la escritura de archivos y el ZIP (`sp_exportar_salidas`) | 1 o 2 responsables |

CONSULTA y OPERADOR tienen negado leer `cfg.CREDENCIAL` y `cfg.sp_credencial_leer`. Capturar credenciales en `cfg.CAPTURA_CREDENCIAL` sí está permitido, porque la vista nunca muestra la contraseña.

Escribir archivos y armar el ZIP usa Automatización OLE y `xp_cmdshell`, y SQL Server solo los permite a sysadmin. Por eso `sp_exportar_salidas` necesita ADMIN. El job diario no se ve afectado porque corre como el Agente.

Un db\_owner podría quitarse a sí mismo la negación sobre las credenciales. El nivel OPERADOR es para gente de confianza del equipo.

**6. Conectarse desde la otra PC**

- Probar el puerto: `Test-NetConnection <servidor> -Port 1433` debe decir `TcpTestSucceeded : True`.
- En SSMS, nombre del servidor:
  - `SERVIDOR` (instancia por omisión)
  - `SERVIDOR\INSTANCIA` (instancia con nombre)
  - `192.168.x.x,1433` (por IP; la coma separa el puerto)
- SSMS 20 o superior cifra la conexión por omisión. Si el servidor no tiene certificado propio, marcar **Confiar en el certificado del servidor** (*Trust server certificate*). Si no, sale un error de cadena de certificados.

**Errores frecuentes al conectar**

| Error | Causa |
| --- | --- |
| 53 / "No se encontró el servidor" | TCP/IP apagado, firewall cerrado o nombre mal escrito |
| 18456 | Usuario sin inicio de sesión, contraseña mal o modo mixto apagado (ver `sys.server_principals` y el log de errores) |
| 4060 | El inicio de sesión no tiene usuario en la base BNABAJ_486 (correr el script 04) |
| Cadena de certificados no confiable | Marcar *Confiar en el certificado del servidor* |

## Migración de los datos de FoxPro

Se hace **una sola vez**, justo antes de la primera corrida en SQL Server. El detalle de cada paso, con los conteos de referencia y qué hacer con cada aviso, está en *Migración paso a paso Banbaj 486*. Trae lo que el proceso necesita para seguir donde se quedó FoxPro: el DAT vigente, el histórico de folios, el consecutivo, los pagos arribados, las etiquetas, las exclusiones y los catálogos de LADA y PNC. **PURGA y DEVOL no se migran.**

### Qué se lleva y a dónde

| CSV (DBF de origen) | Campos que se usan | Destino en SQL Server |
| --- | --- | --- |
| DAT | todos los que existen en `dat.DAT_486` (los demás se ignoran) | `dat.DAT_486` y el periodo vigente en `dat.HISTORIA_FOLIO` |
| HISTORIA | CUENTA, FOLIO, CUENTA2, RIESGO, SEGMENTO, STATUS, TRAMO, ETIQUETA, FE\_ASIG, SDO\_ACT, CAPITAL, TEL1-TEL16, DIRECC1-DIRECC5, ESTADO, EDO | `dat.HISTORIA_FOLIO`: cada asignación anterior como baja (la primera de la cuenta NVA, las siguientes REA); los datos van en `DATOS_BAJA` (JSON). Las fechas de asignación, reasignación y retiro de esos periodos quedan **vacías** y se llenan con las corridas de Banbaj; FE\_ASIG solo sirve para ordenar NVA/REA. historia.dbf no trae correos |
| PURGA | — | **No se usa**: no trae fecha de retiro |
| TAB7 | FOLIO | consecutivo de folios |
| PAGTOT | CUENTA, MONT, FE\_PAG, FE\_REG | `dat.PAGO_ARRIBADO` (origen PAGTOT) |
| ETI, DM1 | CUENTA, ETIQUETA | etiquetas (DMP2, DMP1 del SCBSDOS) |
| TOP | CUENTA2, ETIQUETA | **No se usa**: U1EXT2 sale de ETIQUETA6 de la base maestra |
| STATUS | CUENTA, ESTATUS | etiqueta U1USO4 |
| EXC486 | CUENTA | exclusión de cuentas |
| DIRMAL | CUENTA, DIRECC1 | direcciones malas |
| EMAILMALO | EMAIL, CUENTA | correos malos |
| BLACKLIST | TEL, FE\_AGRE, OS, SOLICITUD | lista negra: OS = requerimiento, FE\_AGRE = fecha, SOLICITUD = quién lo pidió. STATUS X excluye y vacío no; el DBF no trae STATUS, así que todo cuenta como X |

No se migran: **TELBAJ** y **PNC** (se leen de CYBER en cada asignación), **LADA** (ningún proceso la usa) y DEVOL. PURGA tampoco se usa. El programa de FoxPro exporta solo los campos de esta tabla; si alguno no existe en el DBF lo avisa al final.

### Paso 1. Exportar desde FoxPro

1. Detener los procesos del 486 en FoxPro para que nadie escriba en los DBF.
2. Revisar las rutas de los DBF en `cyber/486/EXPORTAR_MIGRACION.prg`. Vienen de los .prg actuales; si algo cambió, ajustar `laF[n, 2]`.
3. Correr `DO EXPORTAR_MIGRACION.prg` en Visual FoxPro. Escribe 13 CSV en `C:\MIGRA486\` sin los registros borrados y muestra cuántos registros salió de cada uno.
4. Si FoxPro corre en otro equipo, copiar la carpeta al servidor de SQL Server (o a una ruta UNC que la cuenta del servicio pueda leer). `BULK INSERT` lee las rutas desde el servidor, no desde la PC de quien ejecuta.

### Paso 2. Revisar sin escribir

```sql
USE [BNABAJ_486];
EXEC ops.sp_migrar_486 @carpeta = N'C:\MIGRA486\';
```

Lee todos los CSV y muestra cuántas filas trae cada uno, cuántas irían a cada destino y los avisos (archivo que falta, columnas que faltan, teléfonos de lista negra que no son de 10 dígitos). No escribe nada. Comparar los conteos con el reporte de FoxPro.

Si los acentos salen mal, probar con `@codepage = '1252'`.

### Paso 3. Cargar

```sql
USE [BNABAJ_486];
EXEC ops.sp_migrar_486 @carpeta = N'C:\MIGRA486\', @confirmar = 1;
```

- Carga todo en una sola transacción: si algo falla, no queda nada a medias.
- Si un destino ya tiene datos (por ejemplo, una prueba anterior), se detiene con un error 50910–50912. Para sobrescribir, agregar `@reemplazar = 1`.
- Para cargar solo una parte: `@solo = N'DAT,HISTORIA'` (destinos: DAT, HISTORIA, CONSECUTIVO, PAGOS, ETIQUETAS, EXCLUSIONES, LADA, PNC).
- Las tablas temporales `stg.MIG_*` se borran al terminar, salga bien o mal.
- Al final pasa lo cargado a la **llave por riesgo** (`ops.sp_llave_riesgo_migrar`): la llave del DAT es la columna `RIESGO` (en TDC el ACC_NUM) y `CUENTA` se queda con la cuenta creada (en TDC la armada: últimos 4 dígitos de PRIME+4DIG + RFC), que también queda en `CTA_BANCO` y es lo que sigue yendo a CYBER. Es parte de la migración, no un paso aparte.
- Antes de cargar revisa la llave: si en el DAT hay una CUENTA vacía o repetida, o un riesgo TDC vacío, de más de 20 caracteres o repetido, no carga nada (error 50913); la revisión con `@confirmar = 0` lista esos casos para corregirlos en FoxPro. El campo REE (estructura, `U1ARCOD3`) viene del DAT de FoxPro tal cual y la primera actualización lo recalcula con las mismas reglas.

La ETIQUETA6 (REE) viene en `DAT.DBF` y se conserva tal cual. Al cargar, `ops.sp_etiqueta6_desde_cyber` completa con CYBER (`U1EXT2`) solo las cuentas que la traen vacía; no pisa lo que trae FoxPro. Si el servidor vinculado todavía no está, sale un aviso; córrelo a mano antes de la primera asignación (`EXEC ops.sp_etiqueta6_desde_cyber @confirmar = 1;`).

### Paso 4. Verificar

```sql
USE [BNABAJ_486];
SELECT COUNT(*) FROM dat.DAT_486;                                   -- = registros de DAT.DBF
SELECT COUNT(*) FROM dat.HISTORIA_FOLIO WHERE CLIENTE = '486';
SELECT COUNT(*) FROM dat.PAGO_ARRIBADO WHERE CLIENTE = '486' AND ORIGEN = 'PAGTOT';
SELECT TIPO, ACTIVO, COUNT(*) FROM cfg.EXCLUSION WHERE CLIENTE = '486' AND ORIGEN = 'MIGRACION DBF' GROUP BY TIPO, ACTIVO;
```

Revisar a ojo unas cuantas cuentas conocidas: saldo, folio, etiqueta y teléfono deben coincidir con FoxPro.

```sql
USE [BNABAJ_486];
SELECT COUNT(*) AS TDC_SIN_CTA_BANCO FROM dat.DAT_486 WHERE SEGMENTO2 = 'TDC' AND CTA_BANCO IS NULL;   -- = 0: todas pasaron a la llave por riesgo
```

### Paso 5. Limpiar

Borrar `C:\MIGRA486\` en la PC de FoxPro y en el servidor, y vaciar la papelera. Los CSV traen datos de clientes.

Cuando no se vaya a migrar (ya en producción), borra también los stores y tablas de la migración con `sql/instalacion/05_limpiar_migracion.sql`: primero con `@confirmar = 0` para ver qué borra y después con `1`. Deja `ops.sp_mig_leer` y `ops.sp_mig_diagnostico`, que siguen usando las cargas de exclusiones.

## Operación diaria

### Lo que hace el job solo

Cada 30 minutos el job corre seis pasos. Si la actualización, la asignación o el arribo fallan (o los gescar no salen bien), el job se **bloquea**: salta al paso 5 (correos) y en las vueltas siguientes los pasos 1 a 4 no hacen nada hasta que alguien revise y lo libere con `EXEC ops.sp_liberar_job @motivo = N'...';` (`EXEC ops.sp_job_estado;` muestra el estado y el motivo). En el historial del job se ve cuál falló (`1 Actualizacion`, `2 Cuadre de pagos`, `3 Asignacion`, `4 Arribo`, `5 Correos`, `6 Cierre`). Se puede correr un solo paso con *Start Job at Step…* o con su procedimiento (`ops.sp_paso_actualizacion`, `ops.sp_paso_cuadre`, `ops.sp_paso_asignacion`, `ops.sp_paso_arribo`, `ops.sp_paso_correos`, `ops.sp_paso_cierre`); `ops.sp_diario_486` corre los seis en orden. El paso 6, desde `CIERRE_DIARIO_HORA` (21:30), manda una vez al día el correo de cierre con la conciliación DAT contra CYBER. Lo que corre el job queda en la bitácora con `ORIGEN = JOB`; lo que corre una persona, con `ORIGEN = MANUAL` y su usuario. Esto es lo que hacen:

1. **Fin de semana:** no hace nada.
2. **Actualización (ACT):** si ya están los archivos de saldos del día, corre `ops.sp_actualizacion_486`. Genera:
   - el plano SCBPAG
   - los scripts de CYBER ACT\_SALDOS, ACT\_VENCIDO, ACT\_PAGMIN y ACT\_PVS\_REE (este último marca PVS/REE en `RCVRY.uda1`), que el job **ejecuta solo en CYBER** al terminar (`ops.sp_act_cyber`)
   - escribe los archivos de la corrida en su carpeta (`ops.sp_exportar_auto`)
   - en cada vuelta posterior cuadra los pagos del SCBPAG contra CYBER (`ops.sp_cuadre_automatico`); si a las 17:00 (`CUADRE_PAGOS_HORA_LIMITE`) falta alguno, manda la lista en el correo de hallazgos
3. **Asignación (ASIG):** solo después de la ACT del día en OK. Toma las bases maestras que ninguna corrida ha cargado, de la carpeta de hoy y de los últimos `ASIG_DIAS_ATRAS` días (5), de la más vieja a la más nueva:
   - Cada base corre **con la fecha de su nombre** (`BASE MAESTRA_CONSUMO 09-12-2026 - SERTEC` → 09/12), aunque se procese otro día: las cuentas quedan con la fecha en que llegó la base. Puede estar en la carpeta de su día o en la de hoy.
   - Si ya corrió una actualización más nueva, a las cuentas existentes no se les cambian los campos que mantiene la actualización (`ASIG_CAMPOS_PROTEGIDOS_ATRASADA`: saldo, vencido, pago mínimo, PVS y segmento); las nuevas sí entran con lo de la base. Llega un hallazgo "Base maestra atrasada".
   - Una segunda base del mismo segmento el mismo día corre como otra asignación. La misma base (el mismo archivo) nunca se asigna dos veces.
   - Si una asignación falla, las siguientes esperan: se corrige y se vuelve a correr a mano, o se revierte y el job la vuelve a tomar.
   - Si hay varias bases del mismo segmento en una carpeta, se toma la de fecha más reciente en el nombre (no por orden alfabético).
   Cada asignación (`ops.sp_asignacion_486`):
   - Manda el correo **INICIO\_ASIG\_486** a Operación.
   - Trae de CYBER las quejas (telbaj del grupo 1) y el plan de numeración vigente.
   - Homologa, valida, asigna folios y aplica exclusiones.
   - Genera SCBSDOS, SCBTEL, sub\_mst, sub\_mail, gescar y la copia del DAT para MIS.
   - Si hay validaciones, manda sus avisos: saldo ≤0 en Consumo, pagos negativos (al equipo de asignaciones) o números cortados por Excel en la base maestra.
   - Con más de 100 cuentas nuevas avisa con ALERTA\_NUEVAS\_486.
4. **Arribo automático a CYBER** (`ops.sp_arribo_automatico`, `ARRIBO_AUTOMATICO = 1`) de las asignaciones de hoy, incluidas las de bases atrasadas que corrieron hoy:
   - **Saldos:** en cuanto detecta que el operador ya subió el SCBSDOS (las cuentas del SCBSDOS de esa asignación ya tienen `DMHOSTUP` del día), escribe y avisa los gescar de nuevas, reasignadas y sin teléfono (este último sale de nuestro archivo de teléfonos).
   - **Teléfonos:** enseguida enciende la bandera 416. Con `TEL_DEPURACION = DIFERENCIA` baja la foto de `PHONE`, la compara con nuestro archivo y sube solo los cambios; si quedaron completos en CYBER, ejecuta `JSP_TELEFONOS_DEPURA_486` (con `ACTUAL`: remesa completa y `JSP_TEL_REMESA_486_BANBAJ`). Apaga la bandera, escribe y avisa el SCBTEL. Si no cuadra (50776) o se inactivaría demasiado (50779), no se toca CYBER, no sale el SCBTEL, se apaga la bandera y llega un hallazgo.
   - **Correos:** con los teléfonos OK, inserta los correos nuevos en `ADDRESS`, enciende la bandera 416, carga la remesa, ejecuta `JSP_CORREOS_486_BANBAJ` y apaga la bandera.
   - **SCBTEL arriba:** en cuanto detecta que los teléfonos nuevos ya están en `PHONE_G1`, marca `ARRIBO SCBTEL` y manda la confirmación.
   - Cada uno corre una sola vez por corrida. Si falla queda `ERROR` en la bitácora y no se reintenta solo.

Las devoluciones que detectan la asignación y la actualización **se aplican solas** salvo que en algún segmento superen el 50 % de sus cuentas en el DAT. Después se escriben los archivos y sale el ZIP con el correo de devolución. El retiro en CYBER también es automático (`RETIRO_CYBER_AUTOMATICO`). Ya no se genera `MX_G1MCT_DVBJIG_*` para `Cyber_00`: AEM toma las cuentas retiradas del día de su vista `aem.RETIROS_HOY`. Si superan el tope, o algún paso automático falla, llega el **correo de hallazgos** (`HALLAZGO_486`) solo al equipo de asignaciones con el detalle y qué hacer.

5. **Correos:** si Database Mail no pudo mandar algún correo (por ejemplo, reiniciaron el servidor de correo), manda un hallazgo una sola vez con la lista. Se reenvían a mano, con el mismo asunto, cuerpo, destinatarios y adjuntos:

   ```sql
   EXEC ops.sp_reenviar_correos @solo_ver = 1;                  -- cuáles no salieron hoy
   EXEC ops.sp_reenviar_correos;                                -- reenvía los de hoy
   EXEC ops.sp_reenviar_correos @desde = '2026-12-10 08:00';    -- desde una hora
   EXEC ops.sp_reenviar_correos @id_envio = 1234;               -- uno en específico
   ```

Si algo falla, la corrida queda en ERROR, el DAT se regresa solo a como estaba (ver *Respaldo y retroceso*) y el job no vuelve a intentar esa misma base o actualización; se corrige y se corre a mano (o se revierte y el job la vuelve a tomar).

### Lo que hace el operador después de cada corrida

**1. Revisar el resultado**

```sql
USE [BNABAJ_486];
SELECT TOP 5 ID_CORRIDA, PROCESO, FECHA_PROCESO, ESTATUS, MENSAJE FROM ops.CORRIDA WHERE CLIENTE = '486' ORDER BY ID_CORRIDA DESC;
SELECT PASO, ESTATUS, REGISTROS, MENSAJE FROM ops.BITACORA WHERE ID_CORRIDA = @id ORDER BY ID;
```

**2. Devoluciones: solo si llegó un hallazgo**

Normalmente ya se aplicaron y cerraron solas (bitácora `RETIRO AUTOMATICO`, `RETIRO ARCHIVOS`, `RETIRO CYBER`). Si llegó el correo de hallazgos:

```sql
USE [BNABAJ_486];
SELECT * FROM ops.DEVOLUCION WHERE ID_CORRIDA = @id AND PROCESADA = 0;   -- retiro detenido por el tope: revisar
EXEC ops.sp_retiro @id;                                                   -- si es correcto, aplicar
EXEC ops.sp_retiro_cerrar @id, @solo_mostrar = 1;                         -- qué pasos faltan
EXEC ops.sp_retiro_cerrar @id;                                            -- archivos, ZIP y correo, RETIRO en CYBER de la devolución
```

**3. Escribir los archivos**

El job ya los escribe al terminar cada corrida (`EXPORTAR_AUTOMATICO`), y la asignación con retiro los escribe con el ZIP. En cuanto están, llega al equipo de asignaciones el correo **ARCHIVOS\_LISTOS\_486** con la carpeta, cada archivo que hay que subir a CYBER con sus líneas y qué sigue (`AVISO_ARCHIVOS`, lista de archivos en `ARCHIVOS_ARRIBO`). Para mandarlo a mano: `EXEC ops.sp_aviso_archivos @id;`. A mano solo hace falta si llegó un hallazgo de que no se pudieron escribir, o para otra carpeta:

```sql
USE [BNABAJ_486];
EXEC ops.sp_exportar_salidas @id, @solo_mostrar = 1;                    -- ver qué se va a escribir
EXEC ops.sp_exportar_salidas @id;                                       -- planos y scripts
EXEC ops.sp_exportar_salidas @id, @zip = 'RETIROS', @enviar_zip = 1;    -- con devolución
```

- Los archivos planos TXT (SCBSDOS, SCBTEL, SCBACTH y SCBPAG) quedan en `C:\Confidencial\BANBAJ\486\SALIDAS\<aaaammdd>_corrida<id>\` y los scripts de Oracle en su subcarpeta `cyber\` (ver *Dónde quedan los archivos*, abajo).
- Ya no se escribe nada en `Q:` (la copia del DAT para MIS se dejó de generar).
- Con `@zip`, los archivos de retiro van en `RETIROS_PAG_486_<mmddaaaahhmmss>.zip`, protegido con contraseña, en la misma carpeta de la corrida.
- Con `@enviar_zip = 1` sale el **correo único de devolución**: Operación con el ZIP y AEM en copia oculta sin el ZIP. Aplica igual para asignación, actualización y retiro por solicitud.

### Dónde quedan los archivos

Todo lo escribe `ops.sp_exportar_salidas`, con la cuenta del servicio de SQL Server. Las rutas `C:\` son del **servidor de SQL Server**, no de la PC de quien ejecuta.

| Qué | Ruta | Parámetro o dónde se cambia |
|---|---|---|
| **Entrada.** Bases maestras y archivos de actualización del banco | `C:\Confidencial\BANBAJ\486\ENTRADAS\<año>\<mes>\<día>\` (= `C:\Confidencial\BANBAJ\486\ENTRADAS\2026\noviembre\26\`). Mes en español y minúsculas, día con dos dígitos. Asignación: `BASE MAESTRA_TARJETA*.csv`, `BASE MAESTRA_CONSUMO*.csv`, `BASE MAESTRA_HIPOTECARIO*.csv`. Actualización: `SERTEC_Saldos_tdc*.txt`, `SERTEC_Saldos_Cons*.txt`, `SERTEC_Saldos_Hip*.txt` (apagado), `SERTEC_Pagos*.txt` | `cfg.ARCHIVO.RUTA` y `PATRON_NOMBRE` |
| **Entrada.** Tablas de CYBER (DELQMST, PHONE, PHONE_G1, ADDRESS, UDA1, RPT_DAT_486_1, PHNVAL, remesas, bitácora de banderas) | Servidor vinculado `[CYBER]` (Oracle), no es carpeta | `CYBER_LINKED_SERVER`, `cfg.sp_cyber_conectar` |
| **Entrada.** Quejas de teléfonos (telbaj, telbaj1, TENOVA1) | Servidor vinculado `[192.168.50.53]` (SQL Server de CYBER) | `TELBAJ_LINKED_SERVER`, `TELBAJ_TABLAS`, `cfg.sp_telbaj_conectar` |
| **Entrada.** Plan de numeración | Servidor vinculado `[192.168.50.51]` | `PNM_LINKED_SERVER`, `PNM_TABLA`, `cfg.sp_telbaj_conectar` |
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
| Asignación | `SCBSDOS.TXT`, `SCBTEL.TXT`, `sub_mst.TXT`, `sub_mail.TXT`, `SCBACTH_486NU.TXT`, `SCBACTH_486REA.TXT`, `SCBACTH_SINTEL.TXT` (al subir los saldos) y `DAT486_<aaaammdd>.txt` (el DAT actualizado) |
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
| `SCBACTH_SINTEL.TXT` | Gescar de cuentas nuevas y reasignadas sin teléfono en nuestro archivo | La asignación; se escribe solo al subir los saldos (o `ops.sp_arribo_gescar_sintel` a mano) | `C:\Confidencial\BANBAJ\486\SALIDAS\20261103_corrida125\SCBACTH_SINTEL.TXT` |
| `SCBACTH_486.TXT` | Gescar de retiro | Retiro (`ops.sp_retiro`) | `C:\Confidencial\BANBAJ\486\SALIDAS\20261103_corrida125\SCBACTH_486.TXT` |
| `SCBPAG.TXT` | Arribo de pagos | Actualización | `C:\Confidencial\BANBAJ\486\SALIDAS\20261103_corrida124\SCBPAG.TXT` |
| `sub_mst.TXT`, `sub_mail.TXT` | Remesas de teléfonos y correos (separadas por `\|`) | Asignación | misma carpeta |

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

**4. Arribar a CYBER**

El operador **solo sube los planos de ancho fijo** con el cargador de CYBER; el resto lo hace el job (diagrama 05 en *Flujo y diagramas*, detalle en `cyber/486/ARRIBO_MANUAL.md`). En cuanto se escriben los archivos llega ARCHIVOS\_LISTOS\_486 con la carpeta y la lista.

**Asignación:**

1. Subir `SCBSDOS.TXT` (el primer aviso solo trae el SCBSDOS y el SCBPAG).
2. En la siguiente vuelta del job (máximo 30 minutos) aparecen los gescar de nuevas, reasignadas y sin teléfono y, si la depuración de teléfonos quedó bien, el `SCBTEL.TXT` (llega un aviso por cada grupo). Subirlos. **No subir el SCBTEL antes de su aviso.**
3. Con el SCBTEL arriba, el job hace el blanqueo (días 1 a 10) y manda la confirmación.

**Actualización:** subir `SCBPAG.TXT`. Los scripts `ACT_*` ya se ejecutaron solos en CYBER y el cuadre de pagos avisa si algo no subió.

**Retiro:** subir `SCBACTH_486.TXT`. El retiro en CYBER ya se hizo solo y AEM ve las cuentas retiradas en `aem.RETIROS_HOY`.

Para ver cómo va, o para correr a mano lo que quedó en ERROR (una vez corregida la causa):

```sql
USE [BNABAJ_486];
SELECT PASO, ESTATUS, REGISTROS, MENSAJE FROM ops.BITACORA
 WHERE ID_CORRIDA = @id AND (PASO LIKE 'ARRIBO%' OR PASO LIKE 'ACT CYBER%' OR PASO LIKE 'RETIRO%' OR PASO LIKE 'BLANQUEO%' OR PASO LIKE 'CONFIRMACION%') ORDER BY ID;
EXEC ops.sp_arribo_automatico;                                   -- revisa y arriba lo que ya esté listo (lo mismo que el job)
EXEC ops.sp_arribar_cyber @id, 'CORREOS', @solo_mostrar = 1;     -- ver los bloques PL/SQL sin ejecutar
EXEC ops.sp_arribar_cyber @id, 'CORREOS';                        -- o 'TELEFONOS'
EXEC ops.sp_act_cyber @id;                                       -- scripts de la actualización pendientes
EXEC ops.sp_retiro_cerrar @id;                                   -- pasos del retiro pendientes
EXEC ops.sp_blanqueo_automatico @id, @forzar = 1;                -- blanqueo
```

Solicitud y autorización del arribo se siguen marcando a mano para el seguimiento de tiempos (el fin lo marca el job):

```sql
USE [BNABAJ_486];
EXEC ops.sp_marcar_arribo @id, 'SOLICITUD';
EXEC ops.sp_marcar_arribo @id, 'AUTORIZACION';
SELECT * FROM ops.v_TIEMPOS_CORRIDA WHERE ID_CORRIDA = @id;
```

Para volver a dejar solo la generación de archivos (depuraciones a mano):

```sql
USE [BNABAJ_486];
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486'
   AND CLAVE IN ('ARRIBO_AUTOMATICO', 'ACT_CYBER_AUTOMATICO', 'BLANQUEO_AUTOMATICO', 'CONFIRMACION_AUTOMATICA', 'RETIRO_CYBER_AUTOMATICO');
```

**5. Cerrar la asignación**

El correo de cierre sale solo al terminar las depuraciones (`CONFIRMACION_AUTOMATICA`). A mano solo si se hicieron a mano:

```sql
USE [BNABAJ_486];
EXEC ops.sp_avisar @id, 'CONFIRMACION_ASIG_486';     -- correo de fin de asignación
```

### Procesos manuales

| Necesidad | Qué correr |
| --- | --- |
| Retiro por solicitud del banco | `EXEC ops.sp_retiro_solicitud @archivo = N'…\cuentas.csv';` revisa. Agregar `@confirmar = 1` para aplicar; lo demás (archivos, ZIP y correo, CYBER, devolución) sale solo. |
| Cambiar una etiqueta | `EXEC ops.sp_etiquetar_campo @campo = 'ETIQUETA1', @archivo = N'…\etiquetas.csv';` El CSV lleva FOLIO,ETIQUETA (o `@tipo_llave = 'CUENTA'`). Agregar `@confirmar = 1` para aplicar. Genera SCBSDOS. |
| SCBSDOS fuera de proceso | `EXEC ops.sp_regenerar_scbsdos @motivo = N'…';` |
| Blanqueo de STATUS (días 1 a 10), si quedó en ERROR | `EXEC ops.sp_blanqueo_automatico @id, @forzar = 1;` |
| Scripts de la actualización en CYBER, si quedaron en ERROR | `EXEC ops.sp_act_cyber @id;` (solo repite lo pendiente; `@solo_mostrar = 1` muestra qué falta) |
| Arribar correos o teléfonos a mano (si el automático quedó en ERROR o está apagado) | `EXEC ops.sp_arribar_cyber @id, 'CORREOS';` o `'TELEFONOS'`. Con `@solo_mostrar = 1` solo muestra los bloques. |
| Correos nuevos desde CYBER (solo arribo manual) | `EXEC ops.sp_bajar_cyber 'CORREOS', @id_corrida = @id;` |
| Gescar de cuentas sin teléfono (solo arribo manual) | `EXEC ops.sp_bajar_cyber 'TELEFONOS', @id_corrida = @id;` |
| Cuadre de pagos a mano (lo hace solo el job) | `EXEC ops.sp_bajar_cyber 'PAGOS', @id_corrida = @id, @fecha = '…';` |
| Lista negra o exclusiones | `EXEC cfg.sp_exclusion_cargar @tipo = 'TELEFONO', @archivo = N'…', @req = '…', @solicita = N'…';` Los teléfonos deben tener 10 dígitos. |
| Correr el día a mano | `EXEC ops.sp_diario_486 @fecha = '…', @forzar = 1;` o directamente `ops.sp_actualizacion_486` / `ops.sp_asignacion_486`. |
| Seguir a mano lo que viene después de la corrida (job apagado): cuadre de pagos y arribo de la asignación | `EXEC ops.sp_continuar_a_mano @fecha = '…';` (o `sql/instalacion/11_continuar_a_mano.sql`), cada vez que el equipo suba algo, hasta que diga `TERMINADO`. Si corres directamente `ops.sp_actualizacion_486` / `ops.sp_asignacion_486`, sin esto no salen los gescar, el SCBTEL, los recordatorios ni el fin de asignación. |
| El banco le cambió el nombre a una columna (llega `VALIDACION_ENTRADA_486`) | `EXEC cfg.sp_layout_cambiar 'MAESTRA_TDC', 'SALDO2', N'encabezado como viene en el archivo';` Dice en qué columna del último archivo lo encontró. Luego volver a correr el proceso. Estado del layout: `SELECT * FROM cfg.v_LAYOUT;` |
| Llegó un estatus, tramo, cartera o tipo de crédito nuevo | `EXEC cfg.sp_catalogo_alta 'ESTATUS_CONSUMO', N'VALOR', N'ETIQUETA';` (`@activo = 0` lo quita). Catálogos: `SELECT * FROM cfg.v_CATALOGO;` |
| Una regla de datos es demasiado estricta | `UPDATE cfg.VALIDACION_DATO SET PCT_MAX = 5 WHERE CODIGO = '…' AND CAMPO = '…' AND TIPO = '…';` (o `ACTIVO = 0`). Qué encontró cada corrida: `SELECT * FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @id;` |

Los procesos que generan archivos los escriben solos al terminar (también el etiquetado y el SCBSDOS fuera de proceso). Si `EXPORTAR_AUTOMATICO = 0`, correr `ops.sp_exportar_salidas` con su corrida.

> Todos los procesos que cambian datos tienen modo de revisión (`@confirmar = 0` o `@solo_mostrar = 1`). Úsalo primero.

## Usuarios externos (AEM, MIS)

AEM y MIS consultan en SQL Server lo que les toca, cada uno con su login de SQL Server y solo en su esquema:

- `aem.DAT_486` y `aem.RETIROS_HOY`: las cuentas retiradas hoy.
- `mis.DAT_486`.

El equipo de asignaciones decide qué columnas ve cada uno en `cfg.VISTA_COLUMNA`: del DAT, de CYBER (los campos de `cfg.CYBER_CAMPO`: ESTATUS de `DELQMST`, ABAN_SR de `RPT_DAT_486_1`, sin ejecutar ningún store), de la base maestra o un valor fijo. Se actualizan solas en la actualización, en la asignación y cuando suben los saldos.

Crear el login (la contraseña no se guarda):

```sql
USE [BNABAJ_486];
EXEC cfg.sp_vista_usuario_login 'AEM', 'aem_banbaj', N'<contraseña>';
EXEC cfg.sp_vista_usuario_login 'MIS', 'mis_banbaj', N'<contraseña>';   -- después de que el equipo active MIS y le ponga columnas
```

Detalle, ejemplos para agregar columnas y qué pasa si algo falla: *Flujo y diagramas*, sección 10.

## Respaldo y retroceso

### Respaldo por corrida

Antes de tocar el DAT, cada corrida (ACT, ASIG, RET, ETI) guarda dos cosas:

- una foto completa del DAT en `ops.RESPALDO_DAT_486`
- el último folio en `ops.RESPALDO_CONTROL`

Se conservan las últimas 15. Para cambiarlo, ajustar el parámetro `RESPALDOS_A_CONSERVAR`.

Revertir una corrida deja el sistema como estaba antes de ella:

- regresa el DAT de la foto
- borra las altas del histórico y reabre las bajas que hizo
- borra sus pagos arribados
- regresa el consecutivo de folios
- vuelve a dejar como vigente la base maestra anterior

### Base maestra: vigente y anterior

Por cada segmento (CONSUMO, TDC, PYME, HIPOTECARIO…) se guardan dos versiones de la base recibida:

- la **vigente** (`VIGENTE = 1`)
- la **anterior** (`VIGENTE = 0`)

Al llegar una base nueva, la anterior se borra, la vigente pasa a anterior y la nueva queda como vigente. Si la corrida se revierte, la anterior vuelve a ser la vigente.

```sql
USE [BNABAJ_486];
SELECT CODIGO, ID_CORRIDA, ARCHIVO, FE_CARGA, COUNT(*) AS FILAS
FROM dat.v_BASE_VIGENTE WHERE CLIENTE = '486'
GROUP BY CODIGO, ID_CORRIDA, ARCHIVO, FE_CARGA;
```

### Retroceso automático

Si una corrida falla a la mitad, el `CATCH` del proceso hace esto:

1. Cierra la corrida en ERROR.
2. Llama `ops.sp_retroceso_automatico`, que la revierte sola.
3. La corrida conserva su estatus ERROR (o CANCELADA) y queda marcada con `REVERTIDA_AUTO = 1`. Así el job no la reintenta en bucle.

Si el retroceso también falla, queda anotado en la bitácora como `RETROCESO AUTOMATICO` con estatus ERROR y llega un `HALLAZGO_486` al equipo de asignaciones con los comandos para revisarlo. El DAT puede estar a medias: no correr otro proceso hasta revertir a mano.

Para **reintentar** después de corregir la causa (archivo mal formado, parámetro, etc.), correr el proceso a mano:

```sql
USE [BNABAJ_486];
EXEC ops.sp_asignacion_486 @fecha = '2026-11-03';      -- o ops.sp_actualizacion_486
```

Para apagar el retroceso automático: `RETROCESO_AUTOMATICO = 0`.

### Una corrida a la vez

La asignación, la actualización, el retiro por solicitud y el etiquetado modifican el DAT, así que nunca corren al mismo tiempo. Si uno está en proceso, el otro no arranca (error 50012) y no deja corrida; el job lo vuelve a intentar en su siguiente vuelta. Si una corrida se quedó colgada en EN\_PROCESO (por ejemplo, se reinició el servidor), cerrarla con `EXEC ops.sp_corrida_finalizar <id>, 'ERROR', N'Se quedó colgada';`.

### Retroceso manual

Sirve para deshacer una corrida que terminó OK pero salió mal (base equivocada, etiqueta incorrecta…).

```sql
USE [BNABAJ_486];
EXEC ops.sp_revertir_corrida @id;                      -- muestra qué cambiaría
EXEC ops.sp_revertir_corrida @id, @confirmar = 1;      -- revierte; la corrida queda REVERTIDA
```

Reglas:

- Solo se puede revertir la corrida más reciente sin revertir. Para ir más atrás, revertir de la más nueva a la más vieja (error 50304).
- Las corridas revertidas automáticamente no estorban.
- Una corrida en proceso no se revierte (50302).
- Mientras otra corrida modifica el DAT, no se revierte nada (50306).
- Sin respaldo, porque es más vieja que las 15 que se conservan, tampoco (50303).
- Después de revertir una ACT o una ASIG, el job la vuelve a correr en su siguiente vuelta si los archivos siguen ahí.

> **Lo que ya se arribó a CYBER no se revierte.** El retroceso solo deshace lo que hay en SQL Server. Si los planos o scripts ya se subieron, hay que corregir en CYBER por separado, por ejemplo regenerando y subiendo un SCBSDOS correcto.

## Salida a producción

### Pruebas de entorno

Antes del paralelo, corre en SSMS, en orden, los scripts de `pruebas_entorno/` (ver su `LEEME.md`). Prueban con los archivos reales del día, sin escribir en CYBER y con los correos redirigidos a tu dirección:

1. `01_modo_prueba_encender.sql`: correos solo a ti, CYBER solo lectura, archivos a una carpeta de prueba y jobs apagados.
2. `02_bajada_cyber.sql`: servidor vinculado y cada tabla de CYBER que usa Banbaj (solo conteos).
3. `03_correos.sql`: perfil de Database Mail, plantillas y un correo real.
4. `04_deteccion_archivos.sql`: qué archivo encuentra cada patrón en la carpeta del día y qué haría el job.
5. `05_lectura_archivos.sql`: lectura y validación de cada archivo, sin tocar el DAT.
6. `06_asignacion_prueba.sql`: actualización y asignación completas, con resumen.
7. `07_revertir_prueba.sql`: deja el DAT como estaba.
8. `08_modo_prueba_apagar.sql`: repone parámetros y jobs. **No lo olvides:** con el modo de prueba encendido no sale ningún correo real ni se escribe nada en CYBER.

Ya en producción, `sql/instalacion/06_limpiar_pruebas.sql` borra los stores y tablas de las pruebas y las corridas de lectura de prueba (primero con `@confirmar = 0`). Después borra `C:\Confidencial\BANBAJ\486\PRUEBA\`.

### Corrida en paralelo con FoxPro

Antes de apagar FoxPro, correr **al menos una semana** los dos sistemas sobre los mismos archivos. Solo FoxPro arriba a CYBER; Banbaj solo genera.

1. Deshabilitar el job (`msdb.dbo.sp_update_job @job_name = N'Banbaj 486 diario', @enabled = 0`) y correr cada día a mano con `ops.sp_diario_486 @fecha = '…'`. Apagar lo automático que escribe en CYBER o manda correos: `UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE IN ('ARRIBO_AUTOMATICO', 'RETIRO_AUTOMATICO', 'RETIRO_CYBER_AUTOMATICO', 'ACT_CYBER_AUTOMATICO', 'BLANQUEO_AUTOMATICO', 'CONFIRMACION_AUTOMATICA', 'CUADRE_AUTOMATICO');`.
2. Para no mandar correos reales, cambiar las listas de `mail.DESTINATARIO` a un correo propio, o usar `@solo_prueba = 1` en `sp_avisar` y `sp_aviso_devolucion`.
3. Escribir los archivos con `ops.sp_exportar_salidas` a una carpeta de pruebas (`@carpeta = N'C:\BANBAJ\PARALELO\'`).
4. Comparar contra lo que generó FoxPro el mismo día:
   - número de líneas por plano
   - SCBPAG, SCBSDOS y SCBTEL línea por línea (por ejemplo, con `fc /n` en Windows)
   - cuentas devueltas
   - folios nuevos
5. Las diferencias esperadas son las que se decidieron, no errores:
   - saldos negativos como cero
   - sin SCBSDOS en la actualización (PVS y REE van en ACT\_PVS\_REE)
   - sin COVID ni Reestructura
   - lista negra solo de 10 dígitos
6. Cuando los archivos coinciden varios días seguidos, migrar de nuevo con `@reemplazar = 1` justo antes del corte, para tomar el DAT final de FoxPro.

### Lista de verificación

- [ ] Base creada y scripts `sql/` corridos sin error
- [ ] Pruebas de entorno (`pruebas_entorno/`) en OK y modo de prueba apagado (`CORREO_PRUEBA_PARA` vacío, `CYBER_SOLO_LECTURA = 0`)
- [ ] Llave por riesgo aplicada (ninguna cuenta TDC con `CTA_BANCO` vacío)
- [ ] `01_configurar_servidor.sql`: OLE, xp\_cmdshell, Database Mail y correo de prueba recibido
- [ ] 7-Zip instalado en el servidor y `RUTA_7ZIP` correcta
- [ ] Cliente de Oracle y proveedor OraOLEDB instalados, con *Allow inprocess*
- [ ] `03_parametros_y_credenciales.sql`: origen de Oracle, credenciales y prueba de STATUS OK
- [ ] La cuenta del servicio de SQL Server puede leer `C:\Confidencial\BANBAJ\486\ENTRADAS\`
- [ ] La cuenta del servicio de SQL Server puede leer las carpetas de entrada y escribir en la salida, en MIS y en C:\\
- [ ] Stores nuevos de Banbaj instalados en CYBER (los de producción, `JSP_CORREOS_486` y `JSP_TELEFONOS_REMESA_486`, y las tablas no se tocan): `RCVRY.JSP_CORREOS_486_BANBAJ` (`cyber/486/oracle/JSP_CORREOS_486_BANBAJ.sql`: solo queda activo el domicilio de la última base maestra) y `RCVRY.JSP_TEL_REMESA_486_BANBAJ` (`cyber/486/oracle/JSP_TEL_REMESA_486_BANBAJ.sql`: optimizado, misma lógica)
- [ ] Usuario de Oracle con los permisos del arribo automático (ver *Permisos en CYBER para el arribo automático*) y columnas de las remesas confirmadas contra los `.CTL`
- [ ] Durante el paralelo, en 0 todo lo que escribe en CYBER o manda correos: `ARRIBO_AUTOMATICO`, `RETIRO_AUTOMATICO`, `RETIRO_CYBER_AUTOMATICO`, `ACT_CYBER_AUTOMATICO`, `BLANQUEO_AUTOMATICO`, `CONFIRMACION_AUTOMATICA` y `CUADRE_AUTOMATICO`; al salir a producción, todos en 1 (proceso autónomo)
- [ ] Lista `ASIGNACIONES_486` con los destinatarios reales del correo de hallazgos
- [ ] Migración hecha y conteos cuadrados con FoxPro
- [ ] `C:\MIGRA486` borrado
- [ ] Listas de correo con los destinatarios reales (Operación, AEM, Asignaciones)
- [ ] Al menos una semana en paralelo sin diferencias inesperadas
- [ ] Job `Banbaj 486 diario` habilitado
- [ ] Procesos 486 de FoxPro apagados
- [ ] Contraseñas rotadas: `sa` de CYBER y usuario de Oracle que aparecían en los .prg
- [ ] Repo JSON\_FILE hecho privado

### Diagnóstico del entorno

Para revisar en cualquier momento lo que suele fallar sin avisar, abre `sql/instalacion/07_diagnostico.sql`. El primer bloque corre `EXEC ops.sp_diagnostico;` y regresa una tabla con OK / AVISO / FALLA y qué hacer en cada caso:

- **Servidor:** SQL Server Agent, cuenta del servicio, Ole Automation, xp_cmdshell y Database Mail.
- **Credenciales y conexiones:** que estén capturadas y se puedan descifrar, el origen de Oracle, los dos servidores vinculados (CYBER Oracle y SQL Server de CYBER), los stores de Banbaj instalados, PHNVAL y `CAT_PNM`.
- **Carpetas:** las de entrada de hoy y las de salida, MIS y ZIP. En estas últimas escribe un archivo de prueba y lo borra.
- **ZIP:** 7-Zip instalado y un ZIP con contraseña de prueba en `RUTA_SALIDA` (se borra).
- **Correo:** perfil de Database Mail, correos fallidos o atorados, envíos con error y listas sin destinatarios.
- **Jobs:** que existan, estén habilitados, su última ejecución y la siguiente.
- **Operación:** corridas colgadas o con error, retrocesos fallidos y pasos con error de la última semana.
- **Asignación:** si está encendido `ASIG_FECHAS_INICIO_MES` y, por base maestra (TDC, Consumo, Hipotecario), qué corrida fue su primera asignación del mes y cuántas cuentas quedaron con esa fecha de recepción, o si aún no llega.
- **Datos y parámetros:** plan de numeración, ladas, quejas, consecutivo, llave del DAT, modo de prueba, procesos automáticos y stores que usa Banbaj.

Con `@escribir = 0` no escribe nada en disco; con `@cyber = 0` no consulta CYBER. Los demás bloques del script son consultas de detalle por tema (archivos generados, correo, jobs, bitácora, teléfonos, fechas de la primera asignación del mes). Nada toca el DAT, escribe en CYBER ni manda correos.

Cada renglón en AVISO o FALLA trae en `QUE_HACER` el comando o los pasos para corregirlo. La columna `ERROR_COMPLETO` trae el error tal como lo dio SQL Server (Msg, nivel, estado, procedimiento, línea y texto completo) y lo que se estaba probando (consulta, ruta o comando). Al final sale **`PARA_COPIAR`**: un solo texto con el servidor, la versión y todos los AVISO/FALLA con su error completo; el mismo texto queda en la pestaña *Mensajes*. Para pedir ayuda, copia ese texto (y, si es un error de servidor vinculado, también lo que diga la pestaña *Mensajes* del proveedor, ej. `ORA-…`). Si el diagnóstico mismo se detiene a la mitad, lo que alcanzó a revisar sale igual, con un renglón FALLA que dice dónde se detuvo. Los errores de conexión y de carpetas se traducen a la causa. Los más comunes:

| Lo que marca | Causa | Qué hacer |
| --- | --- | --- |
| SQL Server Agent detenido | El servicio no está iniciado | Administrador de configuración de SQL Server → SQL Server Agent → Iniciar, y modo de inicio Automático |
| Opción Ole Automation / xp_cmdshell / Database Mail XPs en 0 | No se activó en el servidor | `EXEC sp_configure 'show advanced options', 1; RECONFIGURE; EXEC sp_configure '<opción>', 1; RECONFIGURE;` |
| Credencial no capturada o no se puede descifrar | Falta capturarla, o la base se restauró en otro servidor | `INSERT INTO cfg.CAPTURA_CREDENCIAL (SISTEMA, USUARIO, CLAVE) VALUES (…);` y volver a correr `cfg.sp_cyber_conectar` / `cfg.sp_telbaj_conectar` |
| ORA-12504 / ORA-12514 | El origen de Oracle no trae el servicio | `CYBER_ORACLE_ORIGEN` = `host:1521/SERVICIO` y `EXEC cfg.sp_cyber_conectar;` |
| ORA-12541 / ORA-12170 | No se llega al puerto de Oracle | IP y puerto del origen; firewall al 1521 |
| ORA-01017 / ORA-28000 / ORA-28001 | Contraseña mal, cuenta bloqueada o contraseña expirada | Recapturar `CYBER_ORACLE` o pedir al DBA que desbloquee o cambie la contraseña |
| ORA-00942 / ORA-01031 | Falta permiso o la tabla o el store no existe | GRANT del DBA (ver *Permisos en CYBER para el arribo automático*) |
| Proveedor de Oracle (OraOLEDB) | Falta el cliente de Oracle o *Permitir en proceso* | Ver *Proveedor de Oracle* |
| Proveedor no registrado (MSOLEDBSQL) | El servidor no tiene ese proveedor | `TELBAJ_PROVEEDOR` = `SQLNCLI11` (o instalar MSOLEDBSQL) y `EXEC cfg.sp_telbaj_conectar;` |
| Login failed en 192.168.50.53 o 192.168.50.51 | Ese SQL Server rechaza el usuario | Cada uno tiene su credencial: `CYBER_SQL` para el 50.53 y `PNM_SQL` para el 50.51. Capturar la del servidor que falló y correr `EXEC cfg.sp_telbaj_conectar;` |
| Error de red con 192.168.50.53 o 192.168.50.51 | No se llega al puerto 1433 | `TELBAJ_ORIGEN` / `PNM_ORIGEN` y firewall |
| Cannot resolve the collation conflict | Versión vieja de la lectura de quejas | Volver a correr `sql/45_sp_telefonos.sql` |
| No se pudo escribir en una carpeta (permiso denegado) | La cuenta del servicio no tiene permiso | Propiedades → Seguridad (y Compartir) → Modificar para la cuenta del renglón *Cuenta del servicio* |
| Ruta no encontrada | Se usó `Q:` o la carpeta compartida no existe | Ruta de red completa `\\192.168.50.13\q\…` |
| 7-Zip no instalado o ZIP no terminó bien | Falta 7-Zip, ruta mal o sin permiso en `RUTA_SALIDA` | Instalar 7-Zip o corregir `RUTA_7ZIP`; Modificar en `RUTA_SALIDA` |
| Perfil de Database Mail no existe | Falta configurar el correo | `sql/instalacion/01_configurar_servidor.sql` |
| Correos fallidos | SMTP, puerto o relay | `msdb.dbo.sysmail_event_log`; pedir a sistemas que el SMTP acepte a este servidor |
| Lista sin destinatarios | Nadie recibe esos correos | `EXEC mail.sp_destinatario_alta '<lista>', 'nombre@sertecdf.mx';` |
| Job no existe o deshabilitado | No se instaló o lo apagó el modo de prueba | `sql/instalacion/02_crear_job_486.sql` o `pruebas_entorno/08` |
| Corrida en proceso de hace más de 2 horas | Se quedó colgada y bloquea a las demás | `EXEC ops.sp_corrida_finalizar <id>, 'ERROR', N'Se quedó colgada';` |
| Plan de numeración vacío | No se ha leído el plan de la 50.51 | `EXEC ops.sp_telefonos_refrescar_cyber;` |
| Stores que usa Banbaj no son los nuevos | Se repusieron valores viejos | Poner `CYBER_PROC_CORREOS` y `CYBER_PROC_TELEFONOS` en los stores `_BANBAJ` |

### Solución de problemas

| Error | Qué significa | Qué hacer |
| --- | --- | --- |
| 50470-50472 | Ladas: tabla inválida, sin servidor vinculado o PHNVAL llegó con muy pocos renglones | La copia `cfg.PHNVAL` se queda como estaba. Ver *Teléfonos: ladas válidas* |
| 50830-50839 | Vistas de usuarios: columna, vista o login inválido, o `DELQMST` no regresó cuentas | Ver *Flujo y diagramas*, sección 10. Si CYBER falló, las tablas de los usuarios se quedan con lo último que bajó |
| 50823 | No existe el servidor vinculado CYBER | Capturar la credencial CYBER\_ORACLE y correr `EXEC cfg.sp_cyber_conectar;` |
| Aviso `No existe el servidor vinculado 192.168.50.53` o `cfg.PLAN_NUMERACION está vacío` | Falta el vínculo al SQL Server de CYBER (quejas y plan de numeración) | `EXEC cfg.sp_telbaj_conectar;` y `EXEC ops.sp_telefonos_refrescar_cyber;` (ver *Actualizar servidor*, paso 4) |
| 50812 | Falta `TELBAJ_LINKED_SERVER` | Ponerlo (de fábrica 192.168.50.53) y volver a correr `EXEC cfg.sp_telbaj_conectar;` |
| 50801 | No hay credencial para ese sistema | `INSERT INTO cfg.CAPTURA_CREDENCIAL …` |
| 50802 | La contraseña guardada no se puede descifrar | Pasa si la base se restauró en otro servidor. Volver a capturar la credencial |
| 50850 | No se pudo crear la carpeta o escribir un archivo (OLE) | Revisar que la ruta exista para el servidor (UNC, no Q:), los permisos de la cuenta del servicio y que *Ole Automation Procedures* esté activo |
| 50852 | La contraseña del ZIP trae un carácter prohibido | Quitar `" % & \| < > ^` |
| 50853 | 7-Zip no terminó bien | Revisar `RUTA_7ZIP`, que xp\_cmdshell esté activo y que se pueda escribir en `RUTA_SALIDA` |
| 50940 a 50942 | `05_limpiar_migracion.sql` no borró nada: corrida en proceso, DAT vacío o falta el cambio de llave por riesgo | Esperar la corrida, migrar primero o correr `EXEC ops.sp_llave_riesgo_migrar @confirmar = 1;` |
| 50950 a 50953 | `06_limpiar_pruebas.sql` no borró nada: corrida en proceso, modo de prueba encendido, parámetros de prueba puestos o asignación de prueba sin revertir | Correr `pruebas_entorno/08` o `07`, o dejar `CORREO_PRUEBA_PARA` vacío y `CYBER_SOLO_LECTURA = 0` |
| 50960 | `08_limpiar_salidas_retiradas.sql` no borró nada: hay una corrida en proceso | Esperar a que termine y volver a correrlo |
| 50110 | Falta la actualización OK del día, o no hay consecutivo de folios | Correr primero la ACT. Si falta el consecutivo, migrar CONSECUTIVO |
| 50040 | Una validación canceló la corrida | El mensaje dice cuál. Corregir el archivo y correr el proceso a mano |
| 50025 (llega `VALIDACION_ENTRADA_486`) | La entrada no pasó la validación: falta un encabezado, un valor no está en el catálogo o una regla de datos superó su tolerancia. La corrida queda CANCELADA y el DAT no cambió | Seguir el correo: `cfg.sp_layout_cambiar`, `cfg.sp_catalogo_alta`, ajustar `cfg.VALIDACION_DATO` o pedir el archivo corregido; luego `EXEC ops.sp_asignacion_486 @fecha = '…';` o `ops.sp_actualizacion_486`. Detalle: *Flujo y diagramas*, 09 |
| 50041–50045 | `cfg.sp_layout_cambiar` o `cfg.sp_catalogo_alta` con un archivo, campo o catálogo que no existe | Revisar los nombres en `cfg.v_LAYOUT` y `cfg.v_CATALOGO` |
| 50010–50012 | Ya hay una corrida en proceso: del mismo proceso (50010) o de otro que modifica el DAT (50012); 50011 = otra sesión estaba abriendo una corrida | Esperar a que termine. Si se quedó colgada, ver *Una corrida a la vez* |
| 50300–50306 | Retroceso no permitido | Ver *Retroceso manual* |
| 50900–50906 | A un CSV de migración le faltan columnas | Revisar la exportación de ese DBF |
| 50910–50912 | El destino de la migración ya tiene datos | Agregar `@reemplazar = 1` si de verdad se quiere sobrescribir |
| 50913 | La llave (riesgo) del DAT de FoxPro viene vacía, larga o repetida | Revisar con `@confirmar = 0`, corregir en FoxPro y volver a exportar |
| 50760–50762 | Las columnas de la remesa están mal configuradas | Revisar `CYBER_REMESA_TEL_COLUMNAS` (2 a 4 columnas) y `CYBER_REMESA_MAIL_COLUMNAS` (2 columnas): solo letras, números, `_` y comas |
| 50763–50765 | Arribo pedido sobre una corrida que no es ASIG, con un tipo que no es CORREOS/TELEFONOS o dentro de una transacción abierta | Pasar el número de la asignación y correrlo fuera de `BEGIN TRAN` |
| 50766–50767 | La remesa salió vacía | No se ejecuta para no inactivar todos los teléfonos o correos del 486. Revisar la asignación |
| `ARRIBO CORREOS` / `ARRIBO TELEFONOS` en ERROR (llega el correo de hallazgos) | Oracle rechazó un bloque (permisos, columnas, tabla bloqueada) | El mensaje trae el error de Oracle. Corregir y correr `EXEC ops.sp_arribar_cyber <id>, '<CORREOS\|TELEFONOS>';` |
| El arribo se queda en `ESPERANDO SALDOS` o `ESPERANDO SCBTEL` | No se han subido los saldos (no todas las cuentas del SCBSDOS de esa asignación tienen `DMHOSTUP` del día) o el SCBTEL | `EXEC ops.sp_arribo_automatico;` muestra `SALDOS_DEL_DIA_EN_CYBER` (x de y) y los teléfonos pendientes. Si faltan pocas cuentas por un rechazo del cargador, bajar `ARRIBO_SDOS_MIN_PCT` o dar todo por subido con `EXEC ops.sp_marcar_arribo <id>, 'FIN';` |
| El arribo dice `ESPERANDO SALDOS DE LA CORRIDA n` o `SALDOS POR MARCAR A MANO` | Dos asignaciones el mismo día con cuentas en común: la segunda espera a la primera; si todas sus cuentas venían en la primera (mismo segmento dos veces), `DMHOSTUP` (solo fecha) no distingue cuál se subió | Esperar a que la corrida `n` tenga sus saldos arriba. Para `SALDOS POR MARCAR A MANO`: cuando el equipo confirme que subió ese SCBSDOS, `EXEC ops.sp_marcar_arribo <id>, 'SALDOS';` y el arribo sigue solo |
| El arribo dice `DEPURACION DE TELEFONOS CON ERROR` y no salió el SCBTEL | La remesa de CYBER no tiene los mismos renglones que nuestro archivo (50776) o Oracle dio error | Ver el mensaje en la bitácora (`ARRIBO TELEFONOS`), corregir y `EXEC ops.sp_arribar_cyber <id>, 'TELEFONOS';`. Al quedar OK sale el SCBTEL |
| Correo de hallazgos: retiro detenido por el tope | La devolución de un segmento supera el 50 % de sus cuentas | Revisar la base maestra o el archivo de saldos. Si es correcto: `EXEC ops.sp_retiro <id>; EXEC ops.sp_retiro_cerrar <id>;` |
| Correo de hallazgos: actualización en CYBER con error | Oracle rechazó un script `ACT_*` | Corregir y `EXEC ops.sp_act_cyber <id>;` |
| Correo de hallazgos: pagos que no subieron a CYBER | A la hora límite hay pagos del SCBPAG que no están en `PMTFIL` | Revisar si se subió el SCBPAG o si CYBER lo rechazó; la lista completa está en `ops.RECHAZO` (`CUADRE_PAGOS`) |
| Correo de hallazgos: blanqueo o escritura de archivos con error | Falló bajar status, ejecutar el blanqueo o escribir en `RUTA_SALIDA` | Corregir y `EXEC ops.sp_blanqueo_automatico <id>, @forzar = 1;` o `EXEC ops.sp_exportar_salidas <id>;` |
| Correo de hallazgos: retiro con pasos pendientes | Falló escribir archivos/ZIP/correo o el retiro en CYBER | Corregir lo que dice la tabla y `EXEC ops.sp_retiro_cerrar <id>;` |
| ORA-12504 (el listener no recibió el SERVICE\_NAME) o 50811 | `CYBER_ORACLE_ORIGEN` trae solo la IP | Ponerlo como `IP:1521/NOMBRE_SERVICIO` (el servicio está en el `tnsnames.ora` de la PC que hoy corre sqlldr, o lo da el DBA con `lsnrctl status`) y volver a correr `EXEC cfg.sp_cyber_conectar;` |
| `Bulk load failed due to invalid column value in CSV data file …HISTORIA.csv` | Un campo de texto del DBF (`C` o `V`) trae comillas dobles o un carácter de control: nulo, tabulador o salto de línea (FoxPro no los escapa) | Volver a exportar con la versión actual de `EXPORTAR_MIGRACION.prg`, que los limpia, y copiar otra vez los CSV al servidor. Sale el error 50905 con la fecha del archivo que lee el servidor, los renglones con comillas de más y los caracteres raros; `EXEC ops.sp_mig_diagnostico N'C:\MIGRA486\HISTORIA.csv', <renglón>;` muestra el renglón enmascarado |
| Error de proveedor OraOLEDB | Sin *Allow inprocess* o sin cliente de Oracle | Ver *Proveedor de Oracle* en la configuración |
| No llegan correos | Falla de Database Mail | `SELECT * FROM msdb.dbo.sysmail_event_log ORDER BY log_date DESC;` y `sysmail_faileditems` |

Para cualquier corrida con problema, el detalle siempre queda en `ops.CORRIDA.MENSAJE` y en `ops.BITACORA` (paso por paso).
