# Copista

O Copista digitaliza livros no Mac com um scanner de câmara por cima. Vira-se a página; o Copista fotografa
sozinho quando a página fica parada, separa as duas páginas pela lombada, planifica a curva junto à lombada e
guarda a fotografia original ao lado das páginas que fez dela. Os livros antigos nunca têm de ser espalmados.

Nasceu para a Biblioteca Hortícola, uma biblioteca digital de livros portugueses antigos de horticultura.

**Estado: no princípio, e a mudar.** O Copista é público desde a versão 0.2.1: já se usa em livros a sério, mas
ainda tem arestas por limar e pode mudar de uma versão para a outra.

**Novo na 0.2.4.** Uma capa ou uma folha solta pousada de esguelha, até uns 45°, passa a ser contornada e
endireitada pelas suas próprias bordas, também quando um candeeiro ilumina o tapete à volta dela: antes, uma capa
rodada mais do que uns graus ficava com o contorno torto, ou sem nenhum, e podia passar por um livro aberto. E um
livro aberto seguro por pesos de vidro pousados nas bordas das páginas fica com o cimo e o fundo: as linhas do
próprio livro acima ou abaixo dos pesos passavam por uma régua, e os números das páginas e as primeiras linhas
ficavam de fora.

*Read in English: [README.md](README.md).*

## O que faz

- **Imagem ao vivo** do scanner, no maior tamanho que ele der. O Copista funciona com qualquer câmara de
  documentos UVC (USB Video Class) normal: liga sozinho a primeira câmara USB que não seja da Apple (nunca um iPhone nem
  uma câmara virtual), e qualquer outra câmara que o Mac veja pode escolher-se no menu da câmara.
- **Fotografia automática** (ou à mão, com a barra de espaços): depois de virada a página e de ela ficar parada
  um instante, tira uma fotografia; uma mão que passe sobre a mesma página não a faz tirar outra. Tirado o livro,
  espera pelo seguinte, sem fotografar o tapete vazio nem os pesos de vidro.
- **Livros abertos**: encontra o papel sobre o tapete escuro, separa as páginas pela dobra e planifica cada uma
  com o [UVDoc](https://github.com/tanguymagne/UVDoc), uma pequena rede neuronal a correr em Core ML (cerca de
  0,2 s por página num M4 Pro). A rede vê só a página (o que passa da dobra, e as folhas em leque para lá da
  página, pintam-se da cor do tapete), e uma página com uma tabela é depois posta em esquadria pelas réguas dela.
  A página plana mantém a escala da fotografia.
- **Folhas soltas e capas** são endireitadas (perspectiva) pelo contorno, encontrado com o Apple Vision. Num
  livro fotografado aberto, a primeira e a última fotografia de uma só página são tidas como as capas, a não ser
  que se marquem de outra maneira.
- **Páginas saltadas**: lê os números impressos à medida que se fotografa, e avisa com um som quando parece
  faltar uma página.
- **Luz por igual**: a luz do scanner mede-se uma vez sobre papel branco, e todas as páginas saem com a luz
  por igual.
- **Nada se perde**: a fotografia original fica sempre; refazer, tratar de novo ou retirar uma fotografia passa
  os ficheiros antigos para a pasta `replaced`, nunca para o Lixo.
- **Escala**: mede-se uma vez com uma folha A4 e fica escrita em cada página, para os PDF saírem com o tamanho real.
- **Exportação** em PDF (as páginas JPEG entram sem nova compressão) ou numa pasta de páginas numeradas.
- Em inglês e em português de Portugal, com Ajuda nas duas línguas.

## Requisitos

- macOS 14 Sonoma ou mais recente; para a planificação, recomenda-se um Mac com chip Apple.
- Um scanner de câmara por cima (câmara de documentos) que o Mac veja como câmara: qualquer câmara de documentos
  UVC normal. Sem ele, um scanner simulado passa uma pasta de fotografias, e para folhas soltas qualquer câmara
  serve.
- Para compilar: Xcode 16 ou mais recente. O [XcodeGen](https://github.com/yonaskolb/XcodeGen) só faz falta
  quando se muda a estrutura do projecto.

## A pasta de um livro

Cada livro é uma pasta simples, que qualquer programa lê:

```
o-meu-livro/
  book.json        título, escala, e cada fotografia com as suas páginas, pela ordem de leitura
  originals/       c0001.jpg, c0002.jpg, …   as fotografias originais
  pages/           c0001-L.jpg, c0001-R.jpg, c0002.jpg, …   as páginas tratadas
  replaced/        o que foi refeito, tratado de novo ou retirado
```

Os livros ficam em `~/Pictures/Copista`, a não ser que se escolha outra pasta nas Definições.

## Compilar

Abre-se o `Copista.xcodeproj` no Xcode e corre-se o esquema `Copista`. Na linha de comandos:

```sh
xcodegen generate     # só depois de mudar o project.yml
xcodebuild -project Copista.xcodeproj -scheme Copista -configuration Release build
```

Por omissão a aplicação é assinada só para correr neste Mac, sem conta de programador da Apple. Para assinar com
a própria equipa, copia-se `Config/Local.xcconfig.example` para `Config/Local.xcconfig` e preenche-se (o git
ignora-o).

O tratamento das imagens está num pacote Swift, o `CopistaKit`, com testes próprios (`cd CopistaKit && swift
test`) e uma ferramenta de linha de comandos, o `copista-cli` (os exemplos estão no README em inglês).

Alguns testes correm sobre fotografias de livros a sério, que não estão no repositório: saltam-se, a não ser que
a variável de ambiente `COPISTA_TEST_PHOTOS` indique uma pasta que as tenha. Os detectores foram afinados num
banco de ensaio dessas fotografias, que também não vem incluído.

## Créditos

- UVDoc: F. Verhoeven, T. Magne, O. Sorkine-Hornung, *UVDoc: Neural Grid-based Document Unwarping*,
  SIGGRAPH Asia 2023. Licença MIT; os pesos convertidos vêm com a licença deles
  (`CopistaKit/Sources/CopistaKit/Resources/UVDoc-LICENSE.txt`).

## Licença

MIT: ver [LICENSE](LICENSE).
