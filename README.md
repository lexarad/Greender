# Greender

Addon para **WoW Forever** que te dice **qué farmear, cuánto oro da por hora y qué hacer con lo que llevas en las bolsas**. Todo dentro del juego, en una ventana.

Solo lee la subasta: nunca compra, puja, publica ni cancela nada, y no pulsa teclas por ti. No envía nada a ningún sitio.

## Instalar

1. Descarga Greender desde [CurseForge](https://www.curseforge.com/wow/addons/greender) o el zip de la [última versión](../../releases/latest).
2. Descomprímelo en `World of Warcraft\_forever_\Interface\AddOns\`. Tiene que quedar `Interface\AddOns\Greender\Greender.toc`.
3. Reinicia el juego. En la pantalla de personajes, comprueba que **Greender** está marcado en «Addons».

No hay nada que configurar.

## Usar: cinco pasos

La primera vez, Greender abre una guía con estos mismos pasos y los va marcando sola.

1. Ve a la casa de subastas y habla con el subastador.
2. Pulsa el botón verde **Escanear**. Greender mira los precios. Tarda un minuto. No compra nada.
3. Abre Greender (escribe `/gr` o pulsa su botón del minimapa) y mira **Hoy**: te dice dónde ir.
4. Ve allí y mata bichos. Greender cuenta solo lo que ganas.
5. Al volver, mira **Bolsas**: te dice qué vender y dónde.

Los precios valen para todos los personajes de la cuenta: puedes escanear con el personaje que tengas en la capital y farmear con otro.

## La ventana

| Sección | Qué enseña |
|---|---|
| **Hoy** | Las mejores zonas para tu nivel, con el oro por hora, el botín de cada bicho y un botón para marcarla en el mapa |
| **Bolsas** | Cada objeto que llevas (y lo del banco), cuánto vale y si conviene subastarlo, venderlo al mercader o desencantarlo |
| **Subasta** | El último escaneo y un buscador de precios |
| **Sesión** | Lo que llevas ganado farmeando, a cuánto te sale la hora y el historial de sesiones |
| **Ajustes** | Personaje principal, tamaño de la ventana y una comprobación de que todo funciona |
| **Primeros pasos** | La guía |

La sesión de farmeo empieza sola al saquear el primer bicho y se cierra tras 10 minutos sin saquear. Las tandas de menos de 5 bichos no se guardan.

## Comandos

Todo se puede hacer con el ratón. Si prefieres escribir:

| Comando | Qué hace |
|---|---|
| `/gr` | Abre o cierra la ventana |
| `/gr hoy` | Qué farmear hoy |
| `/gr bolsas` | Qué hacer con lo que llevas |
| `/gr subasta` | Escaneo y buscador de precios |
| `/gr precio paño` | Busca el precio de un objeto |
| `/gr sesion` | Sesión de farmeo (`inicio`, `fin`, `auto`) |
| `/gr escanear` | Escaneo completo si está disponible; si no, el rápido (con la subasta abierta) |
| `/gr ayuda` | Primeros pasos |
| `/gr ajustes` | Ajustes y comprobación del addon |

## De dónde salen los números

- **Precios**: de tu propio escaneo de la subasta. Se descuenta la comisión (5 %, sin verificar en Forever) y se ignoran los precios cebo.
- **Botín y probabilidades**: de Wowhead y de guías de farmeo, con su fuente y fecha a la vista en cada zona. Wowhead no cuenta los cadáveres vacíos, así que en los bichos que no sueltan monedas Greender rebaja esas probabilidades. Cuando farmeas, las va sustituyendo por lo que tú sacas de verdad: con 30 muertes tuyas ya pesan lo mismo que las de fuera.
- **Muertes por hora**: una tabla por diferencia de nivel, con menos ritmo si hay pocos bichos en la zona (según Questie, si lo tienes instalado) o si son inmunes a algo que usa tu clase. Tras media hora farmeando en una zona, solo cuenta tu ritmo real.

Cada cifra dice su procedencia en la ficha de la zona. Lo que no está comprobado en Forever pone «sin verificar».

## Dónde quedan los datos

`World of Warcraft\_forever_\WTF\Account\<TU_CUENTA>\SavedVariables\Greender.lua`

Es un archivo de texto en tu ordenador. El juego lo escribe al salir o al cambiar de personaje.

Probado en el cliente Forever 1.60.1 en español (`## Interface: 16001`).

## Licencia

[MIT](LICENSE).
