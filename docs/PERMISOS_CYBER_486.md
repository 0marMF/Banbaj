---
title: "Permisos en CYBER para Banbaj 486"
subtitle: "Tablas y stores que usa Banbaj y qué necesita en cada uno"
---

# Para qué es este documento

Banbaj 486 (asignación y actualización de Banco Bajío en SQL Server) se conecta a CYBER (Oracle) por un servidor vinculado. Este documento es para el administrador de la base de datos de CYBER: dice qué objetos del esquema `RCVRY` usa Banbaj, qué operación hace en cada uno y para qué proceso.

**El administrador decide cómo dar los permisos** (GRANT directo, rol, sinónimos, store intermedio, etc.). Aquí solo está lo que Banbaj necesita poder hacer.

Notas generales:

- Todo está en el esquema **`RCVRY`**. Banbaj escribe los nombres con el esquema (`RCVRY.DELQMST`), así que no necesita sinónimos.
- El usuario solo necesita conectarse (`CREATE SESSION`). Banbaj **no crea, modifica ni borra** tablas, columnas ni stores de CYBER.
- Banbaj **no usa** los stores de producción `JSP_CORREOS_486` ni `JSP_TELEFONOS_REMESA_486`. Usa tres stores nuevos propios (ver abajo), que el administrador ya instaló.
- Las escrituras van en bloques de 200 sentencias, cada bloque con su `COMMIT`.

# Resumen

| Objeto (`RCVRY.`) | Tipo | Lectura | Escritura | Proceso |
|---|---|---|---|---|
| `DELQMST` | Tabla | SELECT | UPDATE | Asignación, actualización, retiro, blanqueo |
| `UDA1` | Tabla | SELECT | UPDATE | Actualización |
| `RPT_DAT_486_1` | Tabla | SELECT | — | Vistas de usuarios (AEM y MIS) |
| `PHONE` | Tabla | SELECT | — | Teléfonos |
| `PHONE_G1` | Tabla | SELECT | — | Teléfonos |
| `PHNVAL` | Tabla | SELECT | — | Ladas válidas |
| `PMTFIL` | Tabla | SELECT | — | Cuadre de pagos |
| `ADDRESS` | Tabla | SELECT | INSERT | Correos nuevos |
| `JSP_VALIDADOR_TELEFONOS` | Tabla | SELECT | INSERT | Teléfonos |
| `RPT_LOG_CYBER_REG` | Tabla | SELECT | UPDATE | Bandera 416 de las depuraciones |
| `RPT_LOG_CYBER` | Tabla | — | INSERT | Bitácora de la bandera |
| `JSP_TAB_TEL_REMESA_486` | Tabla de trabajo | SELECT | INSERT y vaciar (*) | Depuración de teléfonos |
| `JSP_TAB_MAIL_REMESA_486` | Tabla de trabajo | SELECT | INSERT y vaciar (*) | Depuración de correos |
| `JSP_TAB_TEL_DEPURA_486` | Tabla de trabajo | SELECT | INSERT y vaciar (*) | Depuración de teléfonos por diferencia |
| `JSP_CORREOS_486_BANBAJ` | Store | — | EXECUTE | Depuración de correos |
| `JSP_TEL_REMESA_486_BANBAJ` | Store | — | EXECUTE | Depuración de teléfonos |
| `JSP_TELEFONOS_DEPURA_486` | Store | — | EXECUTE | Depuración de teléfonos por diferencia |

(*) **Vaciar.** Hoy Banbaj vacía las tres tablas de trabajo con `TRUNCATE TABLE` antes de cargar la remesa del día. En Oracle eso solo lo puede hacer el dueño de la tabla o un usuario con `DROP ANY TABLE`. Si el administrador prefiere no dar ese privilegio, hay dos opciones, y Banbaj se ajusta a la que elija:

1. Banbaj cambia el `TRUNCATE` por `DELETE FROM` y basta con `DELETE` sobre esas tres tablas.
2. Un store nuevo, propiedad de `RCVRY`, que haga el `TRUNCATE`, con `EXECUTE` para el usuario de Banbaj.

Las consultas a `ALL_OBJECTS` y `ALL_ERRORS` (el diagnóstico revisa que los tres stores existan, estén VALID y, si no compilan, trae sus errores) solo ven lo que el usuario puede usar, así que no requieren permiso adicional.

# Detalle por objeto

## Tablas de CYBER

### DELQMST

- **SELECT:** cuentas activas del 486 y su estatus (`DMACRC2`), detectar cuándo ya se subieron los saldos (arribo automático), validar los saldos y verificar que los scripts se aplicaron.
- **UPDATE**, por medio de los scripts que genera cada corrida:

| Columnas | Script | Proceso |
|---|---|---|
| `DMCURBAL` | `ACT_SALDOS` | Actualización (saldos) |
| `DMAMTDLQ` | `ACT_VENCIDO` | Actualización (vencido) |
| `DMSTATUS` | `RETIRO` | Retiro de cuentas |
| `DMACAC2`, `DMACRC2`, `DMACDT2`, `DMACSC2` (a NULL) | `BLANQUEO_STATUS` | Blanqueo de estatus |

Siempre con `WHERE` por cuenta (`DMACCTG`).

### UDA1

- **SELECT:** verificar que los scripts se aplicaron y para las vistas de usuarios (AEM y MIS).
- **UPDATE**, siempre con `WHERE` por cuenta:

| Columnas | Script | Proceso |
|---|---|---|
| `U1PAGMIN` | `ACT_PAGMIN` | Actualización (pago mínimo) |
| `U1ARCOD1` (PVS y REE) | `ACT_PVS_REE` | Actualización |
| `U1ACTASIG`, `U1VDOASIG`, `U1MINASIG`, `U1USO1` a `U1USO3` | `ACT_PVS_REE` | Actualización (saldos de temporada) |
| `U1EXT2` (ETIQUETA6) | `ACT_PVS_REE` | Actualización (blanqueo de la etiqueta) |

### RPT_DAT_486_1

- **SELECT:** días desde la última gestión (`ABAN_SR`) para las vistas de usuarios. Solo se lee; Banbaj no ejecuta `PROC_DAT_486`.

### PHONE y PHONE_G1

- **SELECT:** detectar cuándo ya se subieron los teléfonos, bajar los teléfonos de las cuentas y, en la depuración por diferencia, la foto de los teléfonos actuales.

### PHNVAL

- **SELECT:** ladas válidas. Se copia una vez al mes a SQL Server.

### PMTFIL

- **SELECT:** pagos aplicados en CYBER, para el cuadre contra los pagos del banco.

### ADDRESS

- **SELECT:** saber qué correos ya existen.
- **INSERT:** solo los correos nuevos de las cuentas asignadas (paso `MAIL_INSERTA_NUEVOS` de la depuración de correos). No se modifican ni se borran renglones existentes; la activación e inactivación la hace el store `JSP_CORREOS_486_BANBAJ`.

### JSP_VALIDADOR_TELEFONOS

- **SELECT** e **INSERT** (`CLIENTE`, `FECHA`, `TOTAL_TELS`): el registro del total de teléfonos que se suben.

### RPT_LOG_CYBER_REG y RPT_LOG_CYBER

Bandera **416** (proceso de actualización de PHONE G1 y ADDRESS G1 del 486), la misma que usan los procesos actuales:

- `RPT_LOG_CYBER_REG`: **SELECT** y **UPDATE** de `STATUS` y `ETAPA` (1 = actualizando al empezar, 0 al terminar).
- `RPT_LOG_CYBER`: **INSERT** del registro de inicio y fin.

## Tablas de trabajo (remesas)

Son tablas que solo usa el 486. Cada depuración vacía la tabla, la llena con la remesa del día y después ejecuta el store correspondiente.

| Tabla | Operaciones | Columnas que llena |
|---|---|---|
| `JSP_TAB_TEL_REMESA_486` | Vaciar, INSERT, SELECT (Banbaj cuenta lo cargado y lo compara con su archivo antes de ejecutar el store) | Las de la remesa de teléfonos (como `LOAD_TEL_REMESA.CTL`) |
| `JSP_TAB_MAIL_REMESA_486` | Vaciar, INSERT, SELECT | Las de la remesa de correos (como `LOAD_MAIL_REMESA.CTL`) |
| `JSP_TAB_TEL_DEPURA_486` | Vaciar, INSERT, SELECT | `CUENTA`, `AREA`, `TELEFONO`, `ACCION` (solo lo que cambia) |

## Stores

Los tres son **nuevos de Banbaj**; los de producción no se tocan. Sus scripts están en `cyber/486/oracle/` del repositorio.

| Store | Qué hace | Lo llama |
|---|---|---|
| `JSP_CORREOS_486_BANBAJ` | Con la remesa de `JSP_TAB_MAIL_REMESA_486`, activa los correos del 486 que vienen en ella e inactiva los que ya no vienen | Depuración de correos |
| `JSP_TEL_REMESA_486_BANBAJ` | Con la remesa completa de `JSP_TAB_TEL_REMESA_486`, activa e inactiva teléfonos del 486 | Depuración de teléfonos (modo `ACTUAL`) |
| `JSP_TELEFONOS_DEPURA_486` | Aplica solo los cambios de `JSP_TAB_TEL_DEPURA_486` | Depuración de teléfonos (modo `DIFERENCIA`) |

El usuario de Banbaj solo necesita **EXECUTE**. Si los stores son de derechos del definidor (lo normal), lo que hacen por dentro corre con los permisos de `RCVRY`.

# Después de crear el usuario

1. En SQL Server se actualiza la credencial `CYBER_ORACLE` del servidor vinculado con el usuario y la contraseña nuevos.
2. Se corre el diagnóstico (`EXEC ops.sp_diagnostico;`). Deben salir OK la conexión a CYBER y el renglón *Stores de Banbaj en CYBER*: `JSP_CORREOS_486_BANBAJ: VALID · JSP_TEL_REMESA_486_BANBAJ: VALID · JSP_TELEFONOS_DEPURA_486: VALID`.
3. Si falta algún permiso, la bitácora o la pestaña *Mensajes* de SSMS muestran el error de Oracle (`ORA-01031: privilegios insuficientes` o `ORA-00942: la tabla o vista no existe`) con la tabla involucrada.
