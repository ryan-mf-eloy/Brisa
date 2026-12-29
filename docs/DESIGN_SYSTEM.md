# Brisa · linguagem visual

Referência principal fornecida na conversa, **faxina_app.webp**. O recorte mostra a lateral esquerda e parte do terceiro cartão. Preservar as proporções internas, completar o cartão e usar a janela do macOS em vez da barra do navegador. Não copiar o nome do servidor, URLs, números ou marcas de terceiros.

## Medidas de partida

No recorte de 1824 × 1368 px, a lateral ocupa aproximadamente 141 px, o primeiro card 472 × 598 px, intervalos e respiros 37 px, bloco de ícone 68 px, botão inferior 49 px e raio externo 24 px. A escala aproximada de 1,52 px/pt dá uma lateral de 92 pt, intervalo e padding de 24, raios de 16, ícone sobre quadrado de 44 e botão de 32. Janela inicial 1200 × 800, mínima 960 × 640. As três métricas ocupam sempre a mesma linha, com altura entre 360 e 440. Conteúdo com rolagem vertical.

- Lateral fixa, marca circular rosa de vento, divisores, ícones lineares e seleção com fundo elevado. Busca contextual no topo. Caminho, título, estado, atalhos, abas com sublinhado rosa, título de seção e dados.
- SF Pro do sistema. Título 24–26 semibold, seção e rótulo de cartão 18 semibold, valor 40–42 semibold tabular, textos auxiliares 12–14. SF Symbols, sem emojis como controles.
- Cartões com contorno de 1 pt, raio contínuo, ícone e rótulo no topo, leitura grande, explicação curta, gráfico e rodapé Detalhes. Sem séries de exemplo quando um dado faltar.

| Papel | sRGB estimado |
|---|---|
| Fundo / superfície / elevado | #18181C / #212226 / #3B3E46 |
| Contorno | #414249 |
| Texto principal / secundário | #F8F8FA / #B4B6C0 |
| Ação e seleção | #FA6195 |
| CPU / memória / destaque positivo | #FD8E78 / #A596FF / #49CFB2 |
| Atenção / espaço liberável pelo macOS | #E3BF77 / #79B8F7 |

## Componentes compartilhados

| Componente | Uso |
|---|---|
| `ActionStyle` | Botões. Um só botão rosa por área, para a ação principal |
| `EmptyPane` | Vazio, bloqueio e espera em tela cheia: símbolo, título, explicação curta e ação quando houver |
| `Mark` | Marcação de item ou grupo, com estado parcial e leitura por VoiceOver |
| `RiskBadge` | Protegido em cinza, Atenção em dourado, Risco alto em coral, sempre com símbolo e texto |
| `Note` | Explicação ou aviso em linha. Coral para erro, dourado para atenção |
| `VolumeStats` | Capacidade do volume. As parcelas sempre somam o total |
| `Fmt` | Números, tamanhos e datas em pt-BR, qualquer que seja o idioma do Mac |

## Visualizações e interação

CPU em linha coral sobre área translúcida. RAM em meio arco segmentado, leitura em bytes no centro. Cache em barra horizontal por origem com legenda. Capacidade do volume abaixo da grade. Usar hora e escopo em vez de avaliações sem base. Estados de carregamento, indisponibilidade, erro e vazio ocupam o mesmo espaço.

O [DaisyDisk](https://daisydiskapp.com/img/home/intro-ss2.png) orienta apenas os arcos concêntricos e navegação hierárquica. Ângulos proporcionais ao peso, destaque ao apontar e lista equivalente acessível. A [MacPaw](https://macpaw.com/support/cleanmymac/knowledgebase/large-and-old) orienta categorias, filtros, seleção, linhas com tipo, tamanho, data, painel de detalhes e resumo fixo. Manter a paleta principal nas duas telas.

Usar texto e símbolos ao lado das cores, rótulos de acessibilidade, navegação por teclado, foco visível e respeito a reduzir movimento. Calibrar valores aproximados em capturas reais de macOS. Comparar a área interna da janela à referência redimensionada e anotar diferenças em design-qa.md.
