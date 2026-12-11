@echo off
rem =====================================================================
rem  Banbaj 486 - vigilancia fuera del Agente de SQL Server
rem  Si el Agente se detiene, ningun job corre y nadie se entera. Esta tarea
rem  la corre el Programador de tareas de Windows cada 30 minutos y llama a
rem  ops.sp_vigilar_job, que avisa por correo (Database Mail funciona sin el
rem  Agente) si el Agente esta detenido, si el job diario dejo de correr o si
rem  faltan respaldos.
rem
rem  Instalar (en el servidor, como administrador, una vez):
rem    copiar este archivo a D:\BANBAJ\486\vigilar_job_486.cmd y correr:
rem    schtasks /create /tn "Banbaj 486 vigilancia" /sc minute /mo 30 ^
rem      /tr "D:\BANBAJ\486\vigilar_job_486.cmd" /ru "DOMINIO\usuario_servicio" /rp *
rem  El usuario de Windows de la tarea debe estar en sql/instalacion/04_accesos_remotos.sql
rem  como ADMIN: lee el historial de los jobs (msdb), el estado del Agente y manda correo.
rem  El resultado de la ultima vuelta queda en vigilar_job_486.log junto a este archivo.
rem =====================================================================
set SERVIDOR=STCSVASIGNAC044\MULTISQLSERVER
set BASE=BNABAJ_486
sqlcmd -S %SERVIDOR% -d %BASE% -E -b -l 30 -Q "SET NOCOUNT ON; DECLARE @r NVARCHAR(1000); EXEC ops.sp_vigilar_job @resultado = @r OUTPUT; PRINT @r;" > "%~dp0vigilar_job_486.log" 2>&1
