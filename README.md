# Greender

Addon para **WoW Forever** que te dice **cómo ganar más oro**: qué farmear, vender, revender entre tiendas y subasta, fabricar con tus recetas y desencantar. Todo dentro del juego, en una ventana.

El escaneo solo lee precios. En la subasta, Greender solo actúa cuando tú pulsas su botón (un clic tuyo por venta en **Vender** o por compra directa en **Comprar verdes** para desencantar; nunca puja sin compra directa, nunca cancela y no pulsa teclas por ti). No envía nada fuera de tu ordenador.

## Instalar

1. Descarga Greender desde [CurseForge](https://www.curseforge.com/wow/addons/greender) o el zip de la [última versión](../../releases/latest).
2. Descomprímelo en `World of Warcraft\_forever_\Interface\AddOns\`. Tiene que quedar `Interface\AddOns\Greender\Greender.toc`.
3. Reinicia el juego. En la pantalla de personajes, comprueba que **Greender** está marcado en «Addons».

No hay nada que configurar.

## Usar: cinco pasos

La primera vez, Greender abre una guía con estos mismos pasos y los va marcando sola.

1. Ve a la casa de subastas y habla con el subastador.
2. Pulsa el botón verde **Escanear**. Greender mira todos los precios. Tarda cerca de un minuto y solo lee.
3. Abre Greender (escribe `/gr` o pulsa su botón del minimapa) y mira **Ganar** o **Farmear**: te ordena todas las vías para sacar oro ahora mismo.
4. Si sales a farmear, Greender cuenta solo lo que ganas. Si prefieres no farmear, usa **Vender**, **Comprar verdes** o **Suaper** junto a la subasta.
5. Al volver, mira **Bolsas** o **Vender**: te dice qué subastar, qué dar al mercader y qué desencantar.

Los precios valen para todos los personajes de la cuenta: puedes escanear con el personaje que tengas en la capital y farmear o fabricar con otro.

## La ventana

| Sección | Qué enseña |
|---|---|
| **Ganar** | Resumen con la mejor zona por hora, dónde más has sacado de verdad, tu libro de oro de 7 días y las vías sin farmear ordenadas por ganancia (desencantar, fabricar, aprender recetas, reventa, gangas y vender lo que llevas) |
| **Farmear** | Las mejores zonas para tu nivel (87 grupos), con el oro por hora ajustado a tu ritmo real, el botín de cada bicho y un botón para marcarla en el mapa |
| **Bolsas** | Cada objeto que llevas (y lo del banco), cuánto vale y si conviene subastarlo, venderlo al mercader o desencantarlo |
| **Vender** | Pone a la venta lo que marcas 1 de cobre por debajo del rival más barato (2 h por defecto, 1 clic por venta), con botón directo **«Vender materiales desencantamiento»** (incluye bolsa de componentes) y freno ante precios cebo o mejores al mercader |
| **Subasta** | El último escaneo, un buscador de precios y la gráfica de cada objeto: precio, oferta, si sube o baja y si está barato o caro |
| **Suaper** | Reventa entre tiendas y subasta (791 mercaderes + precios vistos en el juego), compras de subasta para el mercader y **Fabricar** con las recetas de tus personajes |
| **Sesión** | Lo que llevas ganado farmeando, a cuánto te sale la hora y el historial de sesiones |
| **Ajustes** | Personaje principal, tamaño de la ventana, el precio en los tooltips y una comprobación de que todo funciona |
| **Primeros pasos** | La guía |

La sesión de farmeo empieza sola al saquear el primer bicho y se cierra tras 10 minutos sin saquear. Las tandas de menos de 5 bichos no se guardan.

## Ciclo rápido de desencantamiento

Si tu personaje tiene Encantamiento:

1. Con la subasta abierta, pulsa **«Comprar verdes»** en el panel lateral de Greender (o entra en **Ganar › Comprar equipo y desencantarlo**).
2. Greender comprueba en vivo el precio actual de las piezas verdes rentables (excluyendo varitas y objetos no desencantables) y deja la mejor en el botón **«Comprar»**. Cada clic compra una pieza hasta cubrir exactamente los huecos libres de tus bolsas normales.
3. Recoge las piezas en el buzón y desencántalas.
4. Vuelve al subastador, pulsa **«Vender materiales desencantamiento»** y publica cada montón con un clic en **«Publicar»**.

## Histórico de precios y oferta

Cada vez que escaneas, Greender apunta el precio más bajo de cada objeto ese día y cuántas unidades hay a la venta. Guarda 60 días.

- **Gráfica**: en Subasta, busca un objeto y pulsa «Ver gráfica». También vale `/gr precio paño`.
- **¿Sube o baja?**: «Subiendo», «Bajando» o «Estable».
- **¿Barato o caro?**: compara el precio de hoy con lo normal de las dos últimas semanas.
- **¿Cuánta oferta?**: «Mucha oferta», «Oferta normal» o «Poca oferta», con las unidades a la venta y las que hay cerca del precio más bajo. La gráfica las enseña como barras.
- **En Bolsas**: «Vende ya», «Espera» o «Vende pocos» combinando precio y oferta.
- **En los tooltips**: al pasar el ratón por cualquier objeto sale su precio, su oferta y si está barato o caro. Se apaga en Ajustes.

Con menos de 3 días de precios, Greender no opina: te dice cuántos días faltan. Si tienes Auctionator, Greender lee también los precios que él ya tenía guardados, así ves gráficas desde el primer día.

## Clics sobre objetos

Funcionan en las listas de Ganar, Farmear, Bolsas, Vender, Subasta y Suaper:

- **Clic derecho**: con la subasta abierta, busca el objeto (también en la pestaña de Auctionator). Con la subasta cerrada, abre su gráfica.
- **Mayús+clic**: enlaza el objeto en el chat.
- **Ctrl+clic**: lo prueba en el probador, si se puede vestir.
- **Tecla propia**: en Atajos de teclado > Greender puedes poner una tecla para abrir y cerrar la ventana.

## Comandos

Todo se puede hacer con el ratón. Si prefieres escribir:

| Comando | Qué hace |
|---|---|
| `/gr` | Abre o cierra la ventana |
| `/gr ganar` | Cómo ganar oro ahora mismo |
| `/gr hoy` | Qué farmear hoy (`/gr farmear`) |
| `/gr bolsas` | Qué hacer con lo que llevas |
| `/gr vender` | Poner en la subasta lo que marcas |
| `/gr materiales` | Marcar y vender materiales de desencantamiento (`/gr desencantado`) |
| `/gr desencantar` | Comprar equipo verde para desencantar (`/gr verdes`) |
| `/gr suaper` | Reventa entre tiendas y subasta, y fabricación |
| `/gr subasta` | Escaneo y buscador de precios |
| `/gr precio paño` | Busca el precio de un objeto |
| `/gr sesion` | Sesión de farmeo (`inicio`, `fin`, `auto`) |
| `/gr escanear` | Escaneo completo si está disponible; si no, el rápido (con la subasta abierta) |
| `/gr ayuda` | Primeros pasos |
| `/gr ajustes` | Ajustes y comprobación del addon |

## De dónde salen los números

- **Precios**: de tu propio escaneo de la subasta. Se descuenta la comisión (5 %, sin verificar en Forever) y se ignoran los precios cebo.
- **Tendencia y «barato / caro»**: de tu histórico (y del de Auctionator, si lo tienes). «Barato» o «caro» es un 15 % por debajo o por encima de lo normal; «subiendo» o «bajando», un cambio de más del 10 %; «mucha» o «poca» oferta, un 30 % por encima o por debajo de las unidades normales. Son reglas de Greender, no datos del juego.
- **Botín y probabilidades**: de Wowhead Forever y de guías de farmeo, con su fuente y fecha a la vista en cada zona. Cuando farmeas, las va sustituyendo por lo que tú sacas de verdad.
- **Muertes por hora**: una tabla por diferencia de nivel corregida con tu ritmo real de muertes, puntos de aparición de Questie e inmunidades de la clase.

Cada cifra dice su procedencia en la ficha. Lo que no está comprobado en Forever pone «sin verificar».

## Dónde quedan los datos

`World of Warcraft\_forever_\WTF\Account\<TU_CUENTA>\SavedVariables\Greender.lua`

Es un archivo de texto en tu ordenador. El juego lo escribe al salir, al recargar o al cambiar de personaje.

Probado en el cliente Forever 1.60.1 en español (`## Interface: 16001`).

## Licencia

[MIT](LICENSE).
