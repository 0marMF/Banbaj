USE [BNABAJ_486];
/* =====================================================================
   Consulta: formato de DMHOSTUP en CYBER (RCVRY.DELQMST)
   ---------------------------------------------------------------------
   Para decidir cómo validar que subieron los saldos del SCBSDOS:
     - si DMHOSTUP guarda la HORA, cada asignación se puede validar contra la
       hora en que terminó su corrida (cubre dos asignaciones del mismo
       segmento el mismo día);
     - si solo guarda la FECHA (todas las horas en 00:00:00), se valida por
       fecha y por cuenta.

   Solo lee; no escribe nada en CYBER. Corre por el servidor vinculado [CYBER]
   (parámetro CYBER_LINKED_SERVER). Córrelo un día en que ya se haya subido un
   SCBSDOS, para que haya cuentas con DMHOSTUP del día.

   Qué mandar de vuelta: el resultado de las consultas 1, 3 y 4.
   Si la 1 dice que DMHOSTUP no es DATE (VARCHAR2, NUMBER…), la 2 a la 4
   pueden fallar: manda la 1 y la 5.

   Si prefieres correrlo directo en Oracle (SQL Developer / Toad), las
   consultas sin OPENQUERY están al final, comentadas.
   ===================================================================== */
SET NOCOUNT ON;

/* 1. Tipo de dato de la columna */
SELECT * FROM OPENQUERY([CYBER], '
select owner, table_name, column_name, data_type, data_length, data_precision, nullable
from all_tab_columns
where owner = ''RCVRY'' and table_name = ''DELQMST'' and column_name = ''DMHOSTUP''');

/* 2. Muestra: las 20 cuentas activas del 486 con el DMHOSTUP más reciente, con fecha y hora */
SELECT * FROM OPENQUERY([CYBER], '
select * from (
  select DMACCT, to_char(DMHOSTUP, ''YYYY-MM-DD HH24:MI:SS'') as DMHOSTUP_FECHA_HORA
  from RCVRY.delqmst
  where DMACCTG = ''1'' and DMCOMPANY = ''486'' and DMSTATUS is null and DMHOSTUP is not null
  order by DMHOSTUP desc)
where rownum <= 20');

/* 3. ¿Guarda hora? Cuántas cuentas de los últimos 7 días tienen hora distinta de 00:00:00 */
SELECT * FROM OPENQUERY([CYBER], '
select count(*) as CUENTAS_7_DIAS,
       sum(case when DMHOSTUP <> trunc(DMHOSTUP) then 1 else 0 end) as CON_HORA,
       count(distinct to_char(DMHOSTUP, ''HH24:MI:SS'')) as HORAS_DISTINTAS,
       to_char(min(DMHOSTUP), ''YYYY-MM-DD HH24:MI:SS'') as MAS_ANTIGUO,
       to_char(max(DMHOSTUP), ''YYYY-MM-DD HH24:MI:SS'') as MAS_RECIENTE
from RCVRY.delqmst
where DMACCTG = ''1'' and DMCOMPANY = ''486'' and DMSTATUS is null
  and DMHOSTUP >= trunc(sysdate) - 7');

/* 4. Por día y hora (últimos 3 días): si guarda hora, aquí se ve a qué hora subió cada SCBSDOS */
SELECT * FROM OPENQUERY([CYBER], '
select to_char(DMHOSTUP, ''YYYY-MM-DD'') as DIA,
       to_char(DMHOSTUP, ''HH24:MI'') as HORA_MINUTO,
       count(*) as CUENTAS
from RCVRY.delqmst
where DMACCTG = ''1'' and DMCOMPANY = ''486'' and DMSTATUS is null
  and DMHOSTUP >= trunc(sysdate) - 3
group by to_char(DMHOSTUP, ''YYYY-MM-DD''), to_char(DMHOSTUP, ''HH24:MI'')
order by 1 desc, 2 desc');

/* 5. Solo si la 1 dice que NO es DATE: el valor tal como está guardado */
-- SELECT * FROM OPENQUERY([CYBER], '
-- select * from (
--   select DMACCT, DMHOSTUP, length(DMHOSTUP) as LARGO
--   from RCVRY.delqmst
--   where DMACCTG = ''1'' and DMCOMPANY = ''486'' and DMSTATUS is null and DMHOSTUP is not null
--   order by DMACCT desc)
-- where rownum <= 20');

/* ---------------------------------------------------------------------
   Las mismas consultas, directo en Oracle:

   select owner, table_name, column_name, data_type, data_length from all_tab_columns
    where owner = 'RCVRY' and table_name = 'DELQMST' and column_name = 'DMHOSTUP';

   select * from (select DMACCT, to_char(DMHOSTUP, 'YYYY-MM-DD HH24:MI:SS') from RCVRY.delqmst
    where DMACCTG = '1' and DMCOMPANY = '486' and DMSTATUS is null and DMHOSTUP is not null
    order by DMHOSTUP desc) where rownum <= 20;

   select count(*), sum(case when DMHOSTUP <> trunc(DMHOSTUP) then 1 else 0 end) as CON_HORA,
          count(distinct to_char(DMHOSTUP, 'HH24:MI:SS')) as HORAS_DISTINTAS
     from RCVRY.delqmst
    where DMACCTG = '1' and DMCOMPANY = '486' and DMSTATUS is null and DMHOSTUP >= trunc(sysdate) - 7;

   select to_char(DMHOSTUP, 'YYYY-MM-DD') DIA, to_char(DMHOSTUP, 'HH24:MI') HORA, count(*)
     from RCVRY.delqmst
    where DMACCTG = '1' and DMCOMPANY = '486' and DMSTATUS is null and DMHOSTUP >= trunc(sysdate) - 3
    group by to_char(DMHOSTUP, 'YYYY-MM-DD'), to_char(DMHOSTUP, 'HH24:MI') order by 1 desc, 2 desc;
   --------------------------------------------------------------------- */
