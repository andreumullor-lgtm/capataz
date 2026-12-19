# Tarea: <titulo>

## Proyecto
- Carpeta: <ruta absoluta del proyecto>
- Contexto minimo: <que es el proyecto, stack, 3-5 lineas>

## Instrucciones para Direccion
Eres el agente `direccion`. NO hagas el trabajo tu misma. Repartelo con subagentes:
el jefe del departamento que corresponda (<jefe-dNN-...>) y de ahi sus ramas.
La verificacion la hace un departamento distinto del que ejecuta (por ejemplo jefe-d08-pruebas).
(En una tarea simple: un unico ejecutor.)

## Que hacer
1. <paso concreto>
2. <paso concreto>

## Que NO tocar
- <rutas, archivos, configuracion que no deben cambiar>
- Nada fuera de la carpeta del proyecto. Nunca imprimas claves ni secretos.

## Regla de respaldo
Antes de eliminar o reemplazar algo, copia el original a `_respaldo-borrados\AAAA-MM-DD\` (misma ruta relativa).

## Verificacion
- <comandos: tests, build, comprobaciones>

## Criterio de hecho
- <condiciones exactas y comprobables; las comprobara un script de aceptacion externo>

## Informe final
Maximo 10 lineas: que se hizo, archivos tocados, resultado de la verificacion, pendientes.

## Reparto del trabajo
NO lances tareas con oc-tarea.ps1 ni con `opencode run` desde dentro de esta tarea: provoca bucles de procesos. Reparte el trabajo con subagentes (herramienta subagent). El script rechaza las llamadas anidadas (exit 3).

## Navegador
Si abres un navegador (preferencia Brave) para revisar o probar, reutiliza una sola pestana y, al terminar (o si falla), cierra todas las pestanas y ventanas que abriste tu. No dejes ninguna abierta. Confirmalo en el informe final.

## Paralelismo
Si la tarea toca varios archivos, reparte cada archivo al subagente mas oportuno y lanzalos EN PARALELO (varias llamadas a subagent en el mismo mensaje), con una lista de archivos por subagente sin solapes y los contratos entre archivos definidos antes. Solo van en orden los archivos con dependencia entre si o compartidos. Nadie edita fuera de su lista.

## Lecciones
Cada agente que intervenga lee sus lecciones aprobadas al empezar y propone como maximo 3 en `lecciones/_pendientes/<agente>.md` al terminar. El informe final incluye el total de lecciones propuestas.
