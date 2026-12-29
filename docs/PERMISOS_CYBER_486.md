---
title: "Permisos en CYBER para Banbaj 486"
subtitle: "Tablas y stores que usa Banbaj y qué necesita en cada uno"
---

# Para qué es este documento

Banbaj 486 (asignación y actualización de Banco Bajío en SQL Server) se conecta a CYBER (Oracle) por un servidor vinculado. Este documento es para el administrador de la base de datos de CYBER: dice qué objetos del esquema `RCVRY` usa Banbaj, qué operación hace en cada uno, para qué proceso y **las consultas y sentencias exactas** que corre, con las columnas que lee y escribe.

**El administrador decide cómo dar los permisos** (GRANT directo, rol, sinónimos, store intermedio, etc.). Aquí solo está lo que Banbaj necesita poder hacer.

**Pendiente con el usuario actual (revisión del 28/12/2026):** con el usuario que nos dieron, la consulta a **`RCVRY.ACTFIL`** da error de permisos. Falta **SELECT en `ACTFIL`** (último SMS y último correo para el reporte de teléfonos a Operación). Mientras tanto, Banbaj sigue intentando esa consulta y, si falla, manda el reporte con FE_SMS y FE_EMAIL vacíos. Se pide generar el usuario nuevo con todos los permisos de este documento.

Notas generales:

- Todo está en el esquema **`RCVRY`**. Banbaj escribe los nombres con el esquema (`RCVRY.DELQMST`), así que no necesita sinónimos.
- El usuario solo necesita conectarse (`CREATE SESSION`). Banbaj **no crea, modifica ni borra** tablas, columnas ni stores de CYBER.
- Banbaj **no usa** los stores de producción `JSP_CORREOS_486` ni `JSP_TELEFONOS_REMESA_486`. Usa tres stores nuevos propios (ver abajo), que el administrador ya instaló.
- Las escrituras van en bloques de 200 sentencias, cada bloque con su `COMMIT`.
- Las lecturas para los reportes a Operación van por `OPENQUERY` (la consulta corre completa en CYBER, sin transacción distribuida). Cada columna se pide como `cast(… as varchar2(400))`.
- Banbaj tiene configurable de qué tabla toma cada dato de CYBER (tabla `cfg.CYBER_BAJADA`). Si CYBER crea una tabla nueva con todo lo que hoy se toma de `RPT_DAT_486_1`, `ACTFIL` y `PHONE`, solo hay que darnos SELECT en esa tabla; los permisos de las otras se pueden revisar después.

# Resumen

| Objeto (`RCVRY.`) | Tipo | Lectura | Escritura | Proceso |
|---|---|---|---|---|
| `DELQMST` | Tabla | SELECT | UPDATE | Asignación, actualización, retiro, blanqueo |
| `UDA1` | Tabla | SELECT | UPDATE | Actualización |
| `RPT_DAT_486_1` | Tabla | SELECT | — | Vistas de usuarios (AEM y MIS) y reporte de DAT a Operación |
| `ACTFIL` | Tabla | SELECT | — | Reporte de teléfonos a Operación (último SMS y correo) |
| `PHONE` | Tabla | SELECT | — | Teléfonos y reporte de teléfonos a Operación |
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

# Detalle por objeto: consultas y sentencias

Estas son las consultas y sentencias **tal como las manda Banbaj**. Las que llevan `<...>` cambian en cada cuenta o cada día. El cliente siempre es `'486'`. Las escrituras (`UPDATE`, `INSERT`) van una por cuenta, en bloques PL/SQL de 200 sentencias con `COMMIT` al final de cada bloque.

## DELQMST

**Lectura**

```sql
-- Estatus de las cuentas activas (bajada diaria)
select DMCOMPANY, DMADL1, DMACCT, DMACRC2, DMACAC2, TO_CHAR(DMACDT2, 'DD/MM/YYYY HH24:MI:SS'), DMACSC2, DMSSNUM
from RCVRY.delqmst where DMACCTG = '1' and DMCOMPANY = '486' and DMSTATUS is null;

-- Cuentas activas con fecha de actualización (detectar el arribo de saldos, validación del día)
select DMACCT, to_char(DMHOSTUP, 'YYYYMMDD')
from RCVRY.delqmst where DMACCTG = '1' and DMCOMPANY = '486' and DMSTATUS is null;

-- Verificar que los scripts se aplicaron (junto con UDA1)
select d.DMACCT, to_char(d.DMCURBAL), to_char(d.DMAMTDLQ), d.DMBPHONE, to_char(u.U1PAGMIN), u.U1ARCOD1, d.DMSTATUS
from RCVRY.delqmst d left join RCVRY.uda1 u on u.U1ACCT = d.DMACCT
where d.DMACCTG = '1' and d.DMCOMPANY = '486' and d.DMSTATUS is null;

-- Vistas de usuarios AEM y MIS (estatus y días de abandono)
select d.dmacct, d.DMACRC2, r.ABAN_SR
from RCVRY.delqmst d left join RCVRY.RPT_DAT_486_1 r on r.CUENTA = d.dmacct
where d.dmacctg = '1' and d.dmcompany = '486' and d.dmstatus is null;

-- Estatus para los reportes a Operación (DMACRC2; aquí se reflejan las actualizaciones)
select cast(to_char(DMACCT) as varchar2(400)) C01, cast(to_char(DMACRC2) as varchar2(400)) C02
from RCVRY.delqmst where DMACCTG = '1' and DMCOMPANY = '486' and DMSTATUS is null;

-- Diagnóstico
select count(*) from RCVRY.delqmst where dmacctg = '1' and dmcompany = '486' and dmstatus is null;
```

También se usa en los `join` de las consultas de `ADDRESS`, `PHONE` y `PMTFIL` (abajo), para limitar todo a las cuentas activas del 486.

**Escritura** (una sentencia por cuenta)

```sql
-- Actualización: saldos (script ACT_SALDOS)
update RCVRY.delqmst set DMCURBAL='<saldo>', dmbphone='<segmento>' Where dmacctg='1' And dmacct='<cuenta>';

-- Actualización: vencido (script ACT_VENCIDO)
update RCVRY.delqmst set dmamtdlq='<vencido>' Where dmacctg='1' And dmacct='<cuenta>';

-- Retiro de cuentas (script RETIRO)
update RCVRY.delqmst set dmstatus='<status>' where dmacctg='1' and dmacct='<cuenta>';

-- Blanqueo de estatus (script BLANQUEO_STATUS)
update RCVRY.delqmst set DMACAC2=NULL, DMACRC2=NULL, DMACDT2=NULL, DMACSC2=NULL WHERE DMACCTG='1' AND DMACCT='<cuenta>';
```

Columnas que se actualizan: `DMCURBAL`, `DMBPHONE`, `DMAMTDLQ`, `DMSTATUS`, `DMACAC2`, `DMACRC2`, `DMACDT2`, `DMACSC2`.

## UDA1

**Lectura**

```sql
-- Etiqueta 6 actual de las cuentas del 486
select u1acct, u1ext2 from RCVRY.uda1 where u1acct like '486-%' and u1ext2 is not null;
```

Además se usa en el `left join` de la verificación (arriba, sección DELQMST) y, si se configura alguna columna de `UDA1`, en las vistas de usuarios.

**Escritura** (una sentencia por cuenta, script de la actualización)

```sql
-- Pago mínimo (ACT_PAGMIN)
update RCVRY.uda1 set u1pagmin='<pago mínimo>' Where u1acct='<cuenta>';

-- PVS y REE (ACT_PVS_REE)
update RCVRY.uda1 set u1arcod1='<pvs>' ,u1arcod3='<ree>' Where u1acct='<cuenta>';

-- Saldos de temporada (ACT_PVS_REE, noviembre a febrero)
update RCVRY.uda1 set u1actasig='<saldo1>' ,u1vdoasig='<saldo2>' ,u1minasig='<saldo3>' ,u1uso1='<..>' ,u1uso2='<..>' ,u1uso3='<..>' Where u1acct='<cuenta>';

-- Blanqueo de la etiqueta 6 (ACT_PVS_REE)
update RCVRY.uda1 set u1ext2='' Where u1acct='<cuenta>';
```

Columnas que se actualizan: `U1PAGMIN`, `U1ARCOD1`, `U1ARCOD3`, `U1ACTASIG`, `U1VDOASIG`, `U1MINASIG`, `U1USO1`, `U1USO2`, `U1USO3`, `U1EXT2`.

## RPT_DAT_486_1

Solo lectura. Banbaj no ejecuta `PROC_DAT_486`: toma la tabla como esté en ese momento.

```sql
-- Vistas de usuarios: en el left join de la sección DELQMST (CUENTA y ABAN_SR)

-- Reporte de DAT a Operación (al terminar cada asignación y actualización): la gestión que solo tiene CYBER
select cast(to_char(CUENTA) as varchar2(400)) C01, cast(to_char(GRUPO) as varchar2(400)) C02, cast(to_char(ESTATUS) as varchar2(400)) C03,
       cast(to_char(FE_ULT_SR, 'MM/DD/YYYY') as varchar2(400)) C04, cast(to_char(ULT_CA_SR) as varchar2(400)) C05, cast(to_char(ULT_CR_SR) as varchar2(400)) C06,
       cast(to_char(ABAN_SR) as varchar2(400)) C07, cast(to_char(FE_ULT_CR, 'MM/DD/YYYY') as varchar2(400)) C08, cast(to_char(ABAN_CR) as varchar2(400)) C09,
       ... (tel1, tel2, tel3, fe_pp, ULT_VISITA, ULT_CARTA, ULT_SMS, ULT_DISCA, ULT_MAIL, SEG_CICLO, CLASIFICA, sub_pro, ult_herra,
            CONT_VISITA, CONT_CARTA, CONT_SMS, CONT_DIS, CONT_MAIL, ETIQUETA_5, Ctn_Ls, Ctn_Le, etiqueta10, cada una igual) ...
from RCVRY.RPT_DAT_486_1;

select count(*) from RCVRY.RPT_DAT_486_1;   -- diagnóstico
```

## ACTFIL

Solo lectura, para el reporte de teléfonos a Operación: la fecha del último SMS y del último correo de cada cuenta activa (antes `phone.sql`). **Hoy falta este permiso** (ver arriba).

```sql
select cast(to_char(ACACCT) as varchar2(400)) C01,
       cast(to_char(max(case when acrccode = 'SM' then acactdte end), 'DD/MM/RR') as varchar2(400)) C02,
       cast(to_char(max(case when acrccode = 'EM' then acactdte end), 'DD/MM/RR') as varchar2(400)) C03
from RCVRY.actfil where acacctg = '1' and ACACCODE = 'HR' and acrccode in ('SM', 'EM')
and ACACCT in (select DMACCT from RCVRY.DELQMST where DMACCTG = '1' and DMCOMPANY = '486' and DMSTATUS is null)
group by ACACCT;
```

## PHONE

Solo lectura.

```sql
-- Teléfonos activos de las cuentas (bajada)
select p.PHACCT, p.PHAREACODE, p.PHPHONE from RCVRY.delqmst d join RCVRY.phone p on p.PHACCTG = d.DMACCTG and p.PHACCT = d.DMACCT
where d.DMACCTG = '1' and d.DMCOMPANY = '486' and p.PHSTATUS = 'A';

-- Fecha de alta de los teléfonos activos (reporte de teléfonos a Operación)
select cast(to_char(phacct) as varchar2(400)) C01, cast(to_char(phareacode) as varchar2(400)) C02, cast(to_char(phphone) as varchar2(400)) C03,
       cast(to_char(min(phdate), 'DD/MM/RR') as varchar2(400)) C04 from RCVRY.PHONE
where phacctg = '1' and phstatus = 'A' and phacct like '486-%' group by phacct, phareacode, phphone;

-- Foto para la depuración por diferencia
select p.PHACCT, p.PHAREACODE, p.PHPHONE, p.PHSTATUS, p.PHSTCOLLID from RCVRY.phone p
join RCVRY.delqmst d on d.DMACCTG = p.PHACCTG and d.DMACCT = p.PHACCT
where d.DMACCTG = '1' and d.DMCOMPANY = '486' and d.DMSTATUS is null;
```

## PHONE_G1

Solo lectura.

```sql
-- Detectar que ya se subió el SCBTEL
select PHACCT, PHAREACODE, PHPHONE from RCVRY.phone_g1 where PHACCTG = '1' and PHACCT like '486-%';
```

## PHNVAL

Solo lectura, una vez al mes.

```sql
select VTCOMUNA, VTARECOD, VTLENGTH from RCVRY.PHNVAL;
```

## PMTFIL

Solo lectura, para el cuadre de pagos del día.

```sql
select PMACCT, TO_CHAR(PMAMOUNT, 'FM999999999990.00'), TO_CHAR(PMEDATE, 'DD/MM/YYYY') from RCVRY.pmtfil
where PMACCTG = '1' and PMACCT in (select DMACCT from RCVRY.delqmst where DMCOMPANY = '486')
and TRUNC(PMEDATE) = TO_DATE('<AAAA-MM-DD>', 'YYYY-MM-DD');
```

## ADDRESS

```sql
-- Lectura: correos que ya existen en las cuentas activas
select a.ADACCT, a.ADADDR1 from RCVRY.Address a join RCVRY.delqmst d on d.DMACCTG = a.ADACCTG and d.DMACCT = a.ADACCT
where d.DMACCTG = '1' and d.DMCOMPANY = '486' and d.DMSTATUS is null and a.ADTYPE = '3';

-- Escritura: solo correos nuevos (paso MAIL_INSERTA_NUEVOS), mismo formato que el proceso anterior (email.PRG)
INSERT INTO RCVRY.ADDRESS VALUES('<ssnum>','3','','<correo>','','','','','','A','','1','<cuenta>',
  TO_DATE('<DD/MM/YY HH24:MI:SS>','DD/MM/YY HH24:MI:SS'),'zzasg','zzasg',TO_DATE('<DD/MM/YY HH24:MI:SS>','DD/MM/YY HH24:MI:SS'),'');
```

No se modifican ni se borran renglones de `ADDRESS`; la activación e inactivación la hace el store `JSP_CORREOS_486_BANBAJ`.

## JSP_VALIDADOR_TELEFONOS

```sql
-- Renglón del día con el total de teléfonos que se suben (antes lo insertaba FoxPro)
INSERT INTO RCVRY.JSP_VALIDADOR_TELEFONOS (CLIENTE, FECHA, TOTAL_TELS)
SELECT '486', SYSDATE, <total> FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM RCVRY.JSP_VALIDADOR_TELEFONOS WHERE CLIENTE = '486' AND FIN IS NULL AND TRUNC(FECHA) = TRUNC(SYSDATE));
```

El store `JSP_TEL_REMESA_486_BANBAJ` completa ese renglón al terminar.

## RPT_LOG_CYBER_REG y RPT_LOG_CYBER (bandera 416)

```sql
-- Al empezar la depuración de teléfonos o de correos
UPDATE RCVRY.RPT_LOG_CYBER_REG SET STATUS=1, ETAPA='INICIA ACTUALIZACION PHONE 486', ACTIVADO=SYSDATE where id_proc=416;
INSERT INTO RCVRY.rpt_log_cyber VALUES(416,1,SYSDATE,'PRODUCCION','ACTUALIZANDO PHONE G1 486');

-- Al terminar
UPDATE RCVRY.RPT_LOG_CYBER_REG SET STATUS=0, ETAPA='FINALIZA ACTUALIZACION PHONE G1 486' where id_proc=416;
INSERT INTO RCVRY.rpt_log_cyber VALUES(416,2,SYSDATE,'PRODUCCION','FINALIZA PROCESO ACTUALIZACION PHONE G1 486');

-- Diagnóstico: estado de la bandera
select nvl(max(status), -1) from RCVRY.rpt_log_cyber_reg where id_proc = 416;
```

Para correos son las mismas sentencias con `ADDRESS` en el texto de `ETAPA`.

## Tablas de trabajo (remesas)

Cada depuración vacía su tabla, la llena con la remesa del día, cuenta lo cargado (debe cuadrar con el archivo de Banbaj) y después ejecuta el store. El `TRUNCATE` va dentro del bloque PL/SQL como `EXECUTE IMMEDIATE 'TRUNCATE TABLE RCVRY.<tabla>'`.

```sql
-- JSP_TAB_TEL_REMESA_486 (teléfonos, modo ACTUAL)
TRUNCATE TABLE RCVRY.JSP_TAB_TEL_REMESA_486;
INSERT INTO RCVRY.JSP_TAB_TEL_REMESA_486 (CUENTA,AREA,TELEFONO,TIPOTEL) VALUES ('<cuenta>', '<lada>', '<teléfono>', '<tipo>');
select count(*) from RCVRY.JSP_TAB_TEL_REMESA_486;

-- JSP_TAB_MAIL_REMESA_486 (correos)
TRUNCATE TABLE RCVRY.JSP_TAB_MAIL_REMESA_486;
INSERT INTO RCVRY.JSP_TAB_MAIL_REMESA_486 (CUENTA,CORREO) VALUES ('<cuenta>', '<correo>');
select count(*) from RCVRY.JSP_TAB_MAIL_REMESA_486;

-- JSP_TAB_TEL_DEPURA_486 (teléfonos, modo DIFERENCIA: solo lo que cambia)
TRUNCATE TABLE RCVRY.JSP_TAB_TEL_DEPURA_486;
INSERT INTO RCVRY.JSP_TAB_TEL_DEPURA_486 (CUENTA, AREA, TELEFONO, ACCION) VALUES ('<cuenta>', '<lada>', '<teléfono>', '<A/I>');
select count(*) from RCVRY.JSP_TAB_TEL_DEPURA_486;
```

Sobre el `TRUNCATE`, ver la nota (*) del resumen: Banbaj puede cambiarlo por `DELETE FROM RCVRY.<tabla>;` si así se prefiere.

## Stores

Se llaman dentro de un bloque PL/SQL:

```sql
BEGIN RCVRY.JSP_CORREOS_486_BANBAJ; COMMIT; END;
BEGIN RCVRY.JSP_TEL_REMESA_486_BANBAJ; COMMIT; END;                                   -- modo ACTUAL
BEGIN RCVRY.JSP_TELEFONOS_DEPURA_486(416, <cambios>, <quejas>); COMMIT; END;           -- modo DIFERENCIA
```

| Store | Qué hace |
|---|---|
| `JSP_CORREOS_486_BANBAJ` | Con la remesa de `JSP_TAB_MAIL_REMESA_486`, activa los correos del 486 que vienen en ella e inactiva los que ya no vienen |
| `JSP_TEL_REMESA_486_BANBAJ` | Con la remesa completa de `JSP_TAB_TEL_REMESA_486`, activa e inactiva teléfonos del 486 |
| `JSP_TELEFONOS_DEPURA_486` | Aplica solo los cambios de `JSP_TAB_TEL_DEPURA_486` |

Los tres son **nuevos de Banbaj** (scripts en `cyber/486/oracle/` del repositorio); los de producción no se tocan. Si son de derechos del definidor (lo normal), lo que hacen por dentro corre con los permisos de `RCVRY`, y el usuario de Banbaj solo necesita `EXECUTE`.

## Diccionario de Oracle

El diagnóstico revisa los tres stores. Las vistas `ALL_` solo muestran lo que el usuario puede usar, así que no requieren permiso adicional.

```sql
select owner || '.' || object_name, status from all_objects where object_type = 'PROCEDURE'
and ((owner = 'RCVRY' and object_name = 'JSP_CORREOS_486_BANBAJ') or (owner = 'RCVRY' and object_name = 'JSP_TEL_REMESA_486_BANBAJ')
     or (owner = 'RCVRY' and object_name = 'JSP_TELEFONOS_DEPURA_486'));

-- Solo si alguno sale INVALID: sus errores de compilación
select name || ' linea ' || line || ', col ' || position || ': ' || text from all_errors where attribute = 'ERROR' and owner = 'RCVRY' and name = '<store>';
```

# Fuera de CYBER: SQL Server 192.168.50.53

No es parte de la base de CYBER, pero lo usa el mismo proceso. El usuario de SQL Server del 192.168.50.53 (credencial `CYBER_SQL` de Banbaj) necesita **SELECT en `agenda.dbo.contra`**, de donde sale la contraseña del ZIP de los reportes a Operación, como hoy:

```sql
SELECT COUNT(*), MAX(LTRIM(RTRIM(SUBSTRING(contra, 1, 8)))) FROM agenda.dbo.contra WHERE cartera = 'BAJIO';
```

Además conserva el SELECT que ya tiene en `telbaj`, `telbaj1` y `TENOVA1` (quejas de teléfonos).

# Después de crear el usuario

1. En SQL Server se actualiza la credencial `CYBER_ORACLE` del servidor vinculado con el usuario y la contraseña nuevos.
2. Se corre el diagnóstico (`EXEC ops.sp_diagnostico;`). Deben salir OK la conexión a CYBER y el renglón *Stores de Banbaj en CYBER*: `JSP_CORREOS_486_BANBAJ: VALID · JSP_TEL_REMESA_486_BANBAJ: VALID · JSP_TELEFONOS_DEPURA_486: VALID`.
3. Si falta algún permiso, la bitácora o la pestaña *Mensajes* de SSMS muestran el error de Oracle (`ORA-01031: privilegios insuficientes` o `ORA-00942: la tabla o vista no existe`) con la tabla involucrada.
