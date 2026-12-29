<div align="center">

<img src="Brisa/Resources/Assets.xcassets/AppIcon.appiconset/icon-256.png" width="112" alt="Ícone do Brisa">

# Brisa

**Veja como está o seu Mac, descubra o que ocupa espaço e limpe com calma.**

[![Validação](https://github.com/ryan-mf-eloy/Brisa/actions/workflows/validacao.yml/badge.svg?branch=main)](https://github.com/ryan-mf-eloy/Brisa/actions/workflows/validacao.yml)
![macOS 14 ou posterior](https://img.shields.io/badge/macOS-14%2B-18181C?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-FD8E78?logo=swift&logoColor=white)
[![Licença MIT](https://img.shields.io/badge/licen%C3%A7a-MIT-49CFB2)](LICENSE)

[Telas](#telas) · [Instalação](#instalação) · [Como usar](#como-usar) · [Segurança](#segurança-da-limpeza) · [Testes](#testes) · [Documentação](#documentação)

<img src="docs/imagens/visao-geral.png" width="860" alt="Visão geral do Brisa, com espaço livre, medidor de CPU, memória e disco, histórico do processador, memória em uso e cache em disco">

</div>

O Brisa é um aplicativo nativo para macOS, em português brasileiro. Acompanha CPU, memória, temperatura, disco e rede, mostra o que ocupa espaço e ajuda a revisar o que pode sair. Feito em Swift 6, SwiftUI e AppKit.

- **Nada é apagado sozinho.** Nada começa marcado, você confere cada item e tudo vai para a Lixeira.
- **Dá para voltar atrás.** O resultado da limpeza devolve um item, ou todos, ao local original.
- **Só dados reais.** Quando o macOS não informa um valor, a tela diz isso. O que é estimado aparece como estimativa.
- **Privado.** Sem conta, telemetria, servidor ou bibliotecas de terceiros.

> [!NOTE]
> O projeto é distribuído como código-fonte, sem instalador assinado ou notarizado. Os testes automáticos rodam no macOS 15, em Apple Silicon e Intel virtuais. Comece com arquivos descartáveis e veja [o que ainda não foi validado](docs/RELATORIO.md#o-que-não-foi-possível-validar).

## Telas

<table>
<tr>
<td width="50%" valign="top">
<img src="docs/imagens/armazenamento.png" alt="Armazenamento, com gráfico radial e lista de pastas">
<br><b>Armazenamento</b><br>Análise rápida de pastas escolhidas ou profunda do disco. O gráfico e a lista andam juntos, até o arquivo.
</td>
<td width="50%" valign="top">
<img src="docs/imagens/limpeza.png" alt="Limpeza, com cache agrupado por aplicativo">
<br><b>Limpeza</b><br>Cache por app, instaladores, itens vazios, antigos e grandes, com caminho, tamanho, motivo e risco.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/imagens/confirmacao.png" alt="Confirmação do envio à Lixeira">
<br><b>Confirmação</b><br>A última conferência mostra tudo o que será enviado e aceita retirar itens.
</td>
<td valign="top">
<img src="docs/imagens/resultado.png" alt="Resultado da limpeza, com opção de devolver itens">
<br><b>Resultado</b><br>O que foi para a Lixeira, o que ficou e por quê, com a opção de desfazer.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/imagens/temperatura.png" alt="Resumo de temperatura, com histórico e ventoinhas">
<br><b>Temperatura</b><br>Ponto mais quente, histórico, ventoinhas e condição térmica informada pelo macOS.
</td>
<td valign="top">
<img src="docs/imagens/sensores.png" alt="Lista de sensores, com valor atual, mínima e máxima">
<br><b>Sensores</b><br>Todos os sensores reconhecidos, com mínima e máxima da sessão, em °C ou °F.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/imagens/processos.png" alt="Lista de processos por memória">
<br><b>Processos</b><br>Quem usa mais CPU ou memória, com pedido de encerramento normal para apps.
</td>
<td valign="top">
<img src="docs/imagens/rede.png" alt="Diagnóstico de rede">
<br><b>Rede</b><br>Leitura passiva da rota atual, sem testes externos.
</td>
</tr>
</table>

<sub>Capturas do app em execução no macOS 15, em máquinas de teste. As leituras são dessas máquinas, e os arquivos foram criados para o teste.</sub>

## Requisitos

| Item | Versão |
|---|---|
| Sistema | macOS 14 Sonoma ou posterior |
| Processador | Apple Silicon ou Intel |
| Para compilar | Xcode 16 ou posterior |

## Instalação

Clone o repositório:

```bash
git clone https://github.com/ryan-mf-eloy/Brisa.git
```

Abra o projeto:

```bash
open Brisa/Brisa.xcodeproj
```

No Xcode, escolha o esquema **Brisa**, o destino **My Mac** e pressione **⌘R**. Se o Xcode pedir uma identidade de assinatura, escolha **Sign to Run Locally**.

<details>
<summary>Compilar pelo Terminal</summary>

Dentro da pasta do projeto, compile:

```bash
xcodebuild -project Brisa.xcodeproj -scheme Brisa -configuration Release \
  -destination 'platform=macOS' -derivedDataPath ./DerivedData build
```

Depois, abra o aplicativo:

```bash
open ./DerivedData/Build/Products/Release/Brisa.app
```

Se o `xcodebuild` não for encontrado, selecione o Xcode completo em **Xcode → Settings → Locations → Command Line Tools**.

</details>

## Como usar

1. **Visão geral** mostra o espaço livre e sugere o próximo passo.
2. Em **Armazenamento**, marque as pastas e inicie a análise. Ela só lê. Você pode cancelar quando quiser.
3. Abra as pastas pelo gráfico ou pela lista para entender o que ocupa espaço.
4. Em **Limpeza**, filtre e marque o que não precisa mais.
5. Clique em **Revisar limpeza**, confira a lista e confirme o envio à Lixeira.
6. Mudou de ideia? Use **Desfazer envio** no resultado.

Para o primeiro teste, desmarque as pastas sugeridas e adicione uma pasta descartável dentro de Downloads.

### Atalhos

| Atalho | Ação |
|---|---|
| **⌘1** a **⌘6** | Visão geral, Processos, Temperatura, Armazenamento, Limpeza e Rede |
| **⌘F** | Buscar na tela atual |
| **⌘R** | Atualizar as leituras |
| **⌘[** | Voltar |
| **↑ ↓**, **espaço**, **retorno** | Na lista da Limpeza: mover, marcar e abrir um app |

### O que cada número quer dizer

| Leitura | Como interpretar |
|---|---|
| CPU | Precisa de duas leituras para o primeiro valor. Por processo, é medida por núcleo e pode passar de 100% |
| Memória | Estimativa, pode divergir do Monitor de Atividade. A pressão informada pelo macOS é o melhor sinal de falta de memória |
| Temperatura | Valor do sensor mais quente. Os sensores mudam conforme o modelo e não são documentados pela Apple. O aviso de calor vem só da condição térmica do macOS |
| Espaço liberável | O que o macOS pode recuperar sozinho. O Finder já o soma ao espaço disponível |
| Tamanho dos itens | Espaço ocupado no disco, estimado. Clones, compressão e snapshots podem alterar o total |

## Segurança da limpeza

- **Protegidos de verdade.** Itens do sistema, credenciais, downloads em andamento, projetos com controle de versão, bibliotecas de mídia e arquivos sincronizados com a nuvem não podem ser marcados.
- **Conferência dupla.** Cada item é verificado de novo no momento do envio. Se mudou, fica onde está.
- **Sem atalhos perigosos.** O Brisa não segue links, não cruza para outros volumes, não apaga em definitivo e não esvazia a Lixeira.
- **Aplicativos à parte.** A remoção de um app exige confirmação própria e não inclui arquivos associados.
- **Só leitura fora da limpeza.** O Brisa não controla ventoinhas, não muda ajustes e nunca força o encerramento de um app.

O espaço só é liberado quando você esvazia a Lixeira. O **Desfazer envio** vale enquanto o resultado estiver aberto. Depois disso, use **Colocar de Volta** na própria Lixeira.

### Permissões

O Brisa não pede senha de administrador e não precisa de Acesso Total ao Disco. Durante uma análise, o macOS pode perguntar sobre pastas como Downloads ou Documentos. Se você negar, a análise continua nas demais e mostra o que ficou de fora. Para rever a escolha, abra **Ajustes do Sistema → Privacidade e Segurança → Arquivos e Pastas**.

O app roda com Hardened Runtime e fora do App Sandbox, porque precisa ler processos e pastas escolhidas por você. A lista de arquivos fica em um banco temporário, descartado ao fechar.

## Testes

Regras de análise, proteção, limpeza e sensores:

```bash
swift test --package-path BrisaCore
```

App completo, com métricas reais, Lixeira real e interface:

```bash
xcodebuild -project Brisa.xcodeproj -scheme Brisa -destination 'platform=macOS' test
```

Os testes usam apenas arquivos temporários criados por eles. Os de interface precisam de uma sessão gráfica e da autorização de automação do macOS. Para pular essa parte, acrescente `-only-testing:BrisaTests`.

A cada envio, o [fluxo de validação](.github/workflows/validacao.yml) compila e testa tudo no macOS 15, em Apple Silicon e Intel, e guarda as capturas de cada tela. O pacote `BrisaCore` também roda no Linux com Swift 6 e SQLite 3.

## Estrutura

```text
Brisa/
├── App/            Janela, navegação e atalhos
├── DesignSystem/   Cores, tipografia, medidor de vento e controles
├── Features/       Uma pasta por tela
└── Services/       Leituras do sistema, sensores e estado da análise
BrisaCore/          Análise, proteção, Lixeira e fórmulas, sem interface
BrisaTests/         App e integração com o macOS
BrisaUITests/       Navegação, limpeza completa e capturas
docs/               Especificação, arquitetura, testes e relatório
```

## Documentação

| Documento | Conteúdo |
|---|---|
| [Relatório](docs/RELATORIO.md) | O que mudou, resultados dos testes e pendências |
| [Diagnóstico](docs/DIAGNOSTICO.md) | Problemas encontrados na versão original, com evidências |
| [Especificação](docs/ESPECIFICACAO.md) | Fluxos, requisitos e regras para candidatos à limpeza |
| [Arquitetura](docs/ARQUITETURA.md) | Fronteiras do código, fontes de dados e permissões |
| [Linguagem visual](docs/DESIGN_SYSTEM.md) | Princípios, medidas, cores e componentes |
| [Revisão visual](design-qa.md) | Telas conferidas, correções e contraste |
| [Roteiro de testes](docs/TESTES.md) | Passos para validar em um Mac físico |

## Licença

[MIT](LICENSE)
