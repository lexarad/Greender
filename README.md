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
| **Subasta** | El último escaneo, un buscador de precios y la gráfica de cada objeto: si sube o baja y si está barato o caro |
| **Sesión** | Lo que llevas ganado farmeando, a cuánto te sale la hora y el historial de sesiones |
| **Ajustes** | Personaje principal, tamaño de la ventana, el precio en los tooltips y una comprobación de que todo funciona |
| **Primeros pasos** | La guía |

La sesión de farmeo empieza sola al saquear el primer bicho y se cierra tras 10 minutos sin saquear. Las tandas de menos de 5 bichos no se guardan.

## Histórico de precios

Cada vez que escaneas, Greender apunta el precio más bajo de cada objeto ese día y cuántas unidades hay a la venta. Guarda 60 días.

- **Gráfica**: en Subasta, busca un objeto y pulsa «Ver gráfica». También vale `/gr precio paño`.
- **¿Sube o baja?**: «Subiendo», «Bajando» o «Estable».
- **¿Barato o caro?**: compara el precio de hoy con lo normal de las dos últimas semanas.
- **¿Cuánta oferta?**: «Mucha oferta», «Oferta normal» o «Poca oferta», con las unidades a la venta y las que hay cerca del precio más bajo. La gráfica las enseña como barras.
- **En Bolsas**: «Vende» si lo que llevas está caro, «Espera» si está barato o el mercado está lleno, «Vende pocos» si hay mucha oferta.
- **En Hoy**: si lo que más aporta en una zona tiene mucha oferta, un aviso te lo dice con los números.
- **En los tooltips**: al pasar el ratón por cualquier objeto sale su precio y si está barato o caro. Se apaga en Ajustes.

Con menos de 3 días de precios, Greender no opina: te dice cuántos días faltan. Si tienes Auctionator, Greender lee también los precios que él ya tenía guardados, así ves gráficas desde el primer día.

## Clics sobre objetos

Funcionan en las listas de Hoy, Bolsas y Subasta:

- **Clic derecho**: con la subasta abierta, busca el objeto (también en la pestaña de Auctionator). Con la subasta cerrada, abre su gráfica.
- **Mayús+clic**: enlaza el objeto en el chat.
- **Ctrl+clic**: lo prueba en el probador, si se puede vestir.
- **Tecla propia**: en Atajos de teclado > Greender puedes poner una tecla para abrir y cerrar la ventana.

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
- **Tendencia y «barato / caro»**: de tu histórico (y del de Auctionator, si lo tienes). «Barato» o «caro» es un 15 % por debajo o por encima de lo normal; «subiendo» o «bajando», un cambio de más del 10 %; «mucha» o «poca» oferta, un 30 % por encima o por debajo de las unidades normales. Son reglas de Greender, no datos del juego.
- **Botín y probabilidades**: de Wowhead y de guías de farmeo, con su fuente y fecha a la vista en cada zona. Wowhead no cuenta los cadáveres vacíos, así que en los bichos que no sueltan monedas Greender rebaja esas probabilidades. Cuando farmeas, las va sustituyendo por lo que tú sacas de verdad: con 30 muertes tuyas ya pesan lo mismo que las de fuera.
- **Muertes por hora**: una tabla por diferencia de nivel, con menos ritmo si hay pocos bichos en la zona (según Questie, si lo tienes instalado) o si son inmunes a algo que usa tu clase. Tras media hora farmeando en una zona, solo cuenta tu ritmo real.

Cada cifra dice su procedencia en la ficha de la zona. Lo que no está comprobado en Forever pone «sin verificar».

## Dónde quedan los datos

`World of Warcraft\_forever_\WTF\Account\<TU_CUENTA>\SavedVariables\Greender.lua`

Es un archivo de texto en tu ordenador. El juego lo escribe al salir o al cambiar de personaje.

Probado en el cliente Forever 1.60.1 en español (`## Interface: 16001`).

## Licencia

[MIT](LICENSE).
