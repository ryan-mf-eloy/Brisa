# Revisão visual do Brisa

**final result: blocked**

O ambiente Linux não tem AppKit, SwiftUI, Xcode nem acesso a um Mac. A imagem principal está disponível na conversa. Não há captura nativa do produto para medir diferenças. A identidade, os componentes e os tamanhos foram derivados visualmente da referência, sem comprovação de correspondência pixel a pixel.

## Comparação pendente no macOS

1. Executar o app em uma conta de teste, com tema escuro, escala padrão e janela de 1200 × 800 pt. Capturar também 960 × 640 pt. Registrar a escala do monitor.
2. Capturar o painel após pelo menos três amostras e após uma análise real de cache. Conferir a lateral de 92 pt, busca de 324 × 32, espaçamento de 24, cartões de raio 16 e alinhamento dos rodapés. Comparar com faxina_app.webp na área equivalente, descontando moldura do navegador e conteúdo localizado.
3. Conferir as curvas reais, a quantidade de segmentos preenchidos, as proporções do cache e o alinhamento dos textos com números grandes. Inspecionar carregamento, falta de acesso, falha e resultado parcial.
4. Verificar a exploração de pastas pelo radial e pela lista, incluindo níveis pequenos, vazio, seleção e navegação por teclado. Conferir se a lista e a revisão exibem todos os itens marcados, mesmo sob outros filtros.
5. Validar VoiceOver, foco, textos ampliados, aparência com redução de movimento, ausência de cortes e contraste. Corrigir diferenças e repetir a comparação com novas capturas sem dados pessoais.

A janela, os comandos locais, o logotipo de vento do Brisa e a terminologia de sistema são adaptações deliberadas. Não usar uma renderização de navegador para aprovar a interface nativa.
