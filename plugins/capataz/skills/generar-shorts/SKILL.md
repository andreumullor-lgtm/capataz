---
name: generar-shorts
description: Usala cuando el usuario pida generar, mejorar, revisar o subir videos cortos verticales (YouTube Shorts, TikTok, Reels) con guion por frases, voz local Chatterbox en ComfyUI, plantilla Remotion y control de calidad con Whisper y ffmpeg, en un video suelto o en lote.
---

# Generar Shorts

Método probado para producir vídeos cortos verticales en lote, con voz local y control de calidad automático. Esta skill describe el proceso; el plugin **no incluye** los scripts, la plantilla Remotion, los modelos, la voz ni la música. Si el proyecto del usuario ya los tiene, úsalos. Si no, créalos siguiendo estas reglas.

Requisitos: ComfyUI en marcha con un nodo de Chatterbox multilingüe, Whisper large-v3-turbo, Python, Node con Remotion y ffmpeg/ffprobe. Esta skill no necesita OpenCode ni NVIDIA: la generación es local.

## Cómo se trabaja

- La plantilla y el proceso se mejoran **para los vídeos nuevos**. Los ya hechos no se rehacen salvo que el usuario lo pida.
- Nada se sobrescribe: copia de respaldo antes de cambiar código y carpeta nueva para las pruebas.
- Antes de un lote grande, genera **un vídeo de muestra** y espera el visto bueno del usuario. El control de calidad detecta defectos técnicos; no dice si el vídeo gusta.
- Una sola sesión genera sobre los mismos archivos. Si otra sube, que tome los vídeos solo de `listos/`.
- Publicar es un paso aparte: solo cuando el usuario lo pide.

## Carpetas y estado

| Ruta | Contenido |
| --- | --- |
| `pendientes/` | Todo lo renderizado, apto o no. |
| `listos/` | Solo los aptos: `.mp4`, portada, `.srt` y ficha de subida. |
| `publicados/registro.txt` | Qué se ha subido, dónde, cuándo y con qué URL. Se consulta antes de subir para no duplicar. |
| `estado_shorts.json` | Fase y resultado de cada vídeo. Permite reanudar un lote. |
| `defectos.log` | Defectos encontrados, para no repetirlos. |

## Pasos

Un único orquestador ejecuta los pasos 2 a 6 para un id o para un lote, salta lo ya hecho y usa un bloqueo por id.

### 1. Guion

Cada vídeo es una lista de frases. Cada frase lleva el texto, una o más alternativas por si la voz falla y los datos visuales:

```python
("Claude hace el plan y lo revisa.",            # texto hablado
 ["El plan y la revisión son de Claude."],      # alternativas
 {"hi": ["plan", "revisa"], "icon": "🧑‍💼", "big": "Claude", "sub": "planifica y revisa", "color": "violet"})
```

Reglas:
- Gancho de 7 palabras como máximo, sin la marca. La marca va solo al final.
- Frases de 2 a 12 palabras. Entre 8 y 45 s de voz (unas 2,6 palabras por segundo).
- Sin anglicismos que la voz pronuncia mal (pipeline, deploy, commit, prompt).
- Solo datos verificados, guardados en un archivo aparte. Si se dice «gratis», la descripción aclara los límites.
- «POV» va en pantalla, no en la voz.
- Cierre con el nombre del proyecto y dónde encontrarlo.
- Varía el ángulo y el formato (lista de tres, POV, mito y realidad, pregunta, antes y después). No más de unos pocos seguidos con el mismo.

Valida el guion **antes** de gastar GPU: marca en el gancho, palabras repetidas y signos sin pareja son errores; el resto, avisos.

### 2. Voz

- Genera **frase a frase**, no el guion entero, con la misma voz de referencia en todos los vídeos. Usa solo una voz propia o con permiso.
- Parámetros de partida: `exaggeration` 0.5 y `cfg_weight` 0.5; en el gancho, 0.7 y 0.4; `temperature` 0.7, `repetition_penalty` 2.
- Prueba hasta 7 semillas por texto, primero las que más aciertan. Tras 4 tomas malas, pasa al texto alternativo. Para en cuanto una toma sea buena.
- Transcribe cada toma con Whisper y compárala con el texto. Descarta la que no llegue a 0,85 de parecido, la que añada 2 o más palabras (balbuceo final), la de duración anómala y la saturada.
- Diccionario de pronunciación para marcas, aplicado solo al texto que recibe la voz.
- Guarda en caché por texto, semilla, parámetros y voz.
- Acabado por frase: recorte de silencios, paso alto, reducción de ruido, de-esser y sonoridad igualada.

### 3. Tiempos

Recorta los silencios de cada frase, mide la duración real con ffprobe y saca los tiempos por palabra con Whisper. Whisper turbo los devuelve comprimidos: reescálalos para que la última palabra acabe con el audio.

### 4. Plantilla (Remotion, 1080x1920, 30 fps)

- Texto del gancho ya visible en el fotograma 0 y un cambio visual fuerte en el segundo 1.
- Subtítulos en caja, bloques de 4 palabras como máximo, cortados en la puntuación y sin acabar en palabra de enlace. Se resalta la palabra que suena.
- Paleta, tipografía, transición y portada distintas por vídeo, con contraste AA (4,5:1).
- Contenido dentro de la zona segura de cada red, barra de progreso y cierre de al menos 1,5 s.
- Capturas reales cuando se habla del producto.
- Música por debajo de la voz (ducking) y efectos solo en cortes y gancho.
- Aviso «Voz generada con IA».
- Los id de composición, sin tildes ni guiones bajos: Remotion no los admite.

### 5. Render

Un solo bundle reutilizado mientras no cambie el código, un navegador y 2 renders en paralelo. Borrador en baja resolución para revisar; final con CRF 15. Audio final a −14 LUFS y pico por debajo de −1 dBTP. Saca portada y mosaico de fotogramas.

### 6. Control de calidad

Automático, y solo pasa a `listos/` si no hay ningún defecto:
- 1080x1920, 30 fps, menos de 59 s y duración acorde con la voz.
- −14 LUFS ±1, pico máximo −1 dBTP, sin silencios de más de 0,8 s.
- Sin fotogramas negros ni imagen congelada más de 3 s.
- Cada frase transcrita con Whisper: parecido mínimo 0,8 y sin balbuceo final.

Después, mira tú el mosaico: gancho legible, subtítulos sin cortes raros, iconos coherentes, nada fuera de la zona segura, emojis visibles y URL final legible.

Si falla una frase, respalda y regenera **solo esa frase**, y vuelve a renderizar. Máximo 2 intentos por vídeo; después, cambia el texto.

### 7. Ficha y subida

La ficha lleva título con el gancho (100 caracteres como máximo), descripción y hashtags por red, comentario fijado y subtítulos SRT.

Antes de subir, confirma con el usuario qué vídeos y en qué redes, y comprueba el registro. Lo aprendido:
- **YouTube**: un canal sin verificar tiene un tope diario de subidas bajo. Verificarlo por teléfono lo hace el usuario.
- **TikTok**: una app de API sin auditar solo publica en privado; se sube desde TikTok Studio. Tras muchas subidas seguidas puede dejar de publicar sin avisar: comprueba la lista de contenido. Los vídeos en revisión salen como «Solo yo» hasta que se aprueban.
- **Instagram**: muchas publicaciones seguidas pueden provocar una verificación humana. Si aparece, para y avisa; la completa el usuario.
- Reparte las subidas entre varios días. Nunca intentes saltarte un límite, un CAPTCHA o una verificación.
- Si el archivo supera el límite del navegador, sube una copia de menor tasa de bits y conserva el original.

Anota cada URL en el registro. A las 48 h mide visualizaciones, retención y me gusta, y usa el resultado para elegir los siguientes ganchos y formatos.

## Qué informar al terminar

Vídeos aptos y no aptos con el defecto y el segundo, ruta de los archivos, qué se ha subido y qué no, y lo que no se ha comprobado.
