# Greender

Addon para **WoW Forever** que apunta lo que hay en la subasta y lo que sacas farmeando. Solo lee: nunca compra, puja, publica ni cancela nada, y no pulsa teclas por ti.

## Instalar

1. Descarga `Greender-x.y.z.zip` de la [última versión](../../releases/latest).
2. Descomprímelo en `World of Warcraft\_forever_\Interface\AddOns\`. Tiene que quedar `Interface\AddOns\Greender\Greender.toc`.
3. Reinicia el juego. En la pantalla de personajes, comprueba que **Greender** está marcado en «Addons».

No hay nada que configurar: el addon usa la cuenta, el reino y el personaje con los que entres.

## Usar

**Subasta.** Abre la casa de subastas. A su lado sale un panel con dos botones:

- **Escanear todo**: precio de todas las subastas. Tarda uno o dos minutos y el juego solo lo deja repetir cada cierto tiempo.
- **Rápido + vigilados**: precio mínimo y unidades de cada objeto. Se puede repetir cuando quieras.

**Farmeo.** No hay que hacer nada: la sesión empieza sola al saquear el primer bicho y se cierra tras 10 minutos sin saquear. Guarda cuántos bichos matas, qué sueltan, dónde y cuánto tiempo llevas. Las tandas de menos de 5 bichos no se guardan.

**Guardar.** El juego escribe los datos en disco al hacer `/reload`, al cambiar de personaje o al salir.

## Comandos

| Comando | Qué hace |
|---|---|
| `/gr` | Lista de comandos |
| `/gr estado` | Resumen de lo guardado |
| `/gr escanear` | Escaneo completo (o el rápido, si el completo no está disponible) |
| `/gr rapido` | Escaneo rápido |
| `/gr sesion` | Empieza o para a mano una sesión de farmeo |
| `/gr sesion auto` | Activa o desactiva el arranque automático de las sesiones |
| `/gr yo` | Guarda nivel, profesiones, oro y bolsas |
| `/gr diag` | Diagnóstico del cliente, por si algo falla |
| `/gr errores` | Errores guardados del addon |

## Dónde quedan los datos

`World of Warcraft\_forever_\WTF\Account\<TU_CUENTA>\SavedVariables\Greender.lua`

Es un archivo de texto en tu ordenador. El addon no envía nada a ningún sitio.

## Qué falta

Este repositorio trae solo el addon, que recoge los datos. El analizador que los convierte en un informe (qué farmear, qué vender y qué fabricar) todavía no está publicado.

Probado en el cliente Forever 1.60.1 en español (`## Interface: 16001`).

## Licencia

[MIT](LICENSE).
