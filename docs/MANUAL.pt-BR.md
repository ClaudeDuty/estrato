# Manual do usuário do Estrato

[English version](MANUAL.md)

Este manual descreve o Estrato 1.0 e 1.1: o aplicativo (`estrato.exe`) e a ferramenta de linha de
comando (`estrato-cli.exe`). Ele segue a versão para Windows. Para Linux, veja também
[Estrato no Linux](#estrato-no-linux). Os nomes em **negrito** são os botões, itens de menu e opções
da interface em português.

**Conteúdo**

1. [Primeiros passos](#primeiros-passos)
2. [A janela principal](#a-janela-principal)
3. [Páginas](#páginas)
4. [Escrever e fazer commit](#escrever-e-fazer-commit)
5. [Buscar e substituir](#buscar-e-substituir)
6. [Histórico e Lixeira](#histórico-e-lixeira)
7. [Senhas e chave de recuperação](#senhas-e-chave-de-recuperação)
8. [Bloqueio e bandeja](#bloqueio-e-bandeja)
9. [Backups](#backups)
10. [Verificar um caderno](#verificar-um-caderno)
11. [Preferências](#preferências)
12. [Atalhos de teclado e mouse](#atalhos-de-teclado-e-mouse)
13. [Linha de comando](#linha-de-comando)
14. [Dúvidas e problemas](#dúvidas-e-problemas)
15. [Estrato no Linux](#estrato-no-linux)

## Primeiros passos

### Instalar

Não há instalador. Extraia o `.zip` inteiro em uma pasta e abra o `estrato.exe`. Mantenha a
`sqlite3.dll` e a pasta `languages` ao lado dele.

O Estrato usa o idioma do Windows quando há tradução. Para escolher outro, use **Menu** >
**Preferências...** e reinicie o programa.

As preferências ficam no arquivo `estrato.ini`, ao lado do programa quando é possível gravar nessa
pasta, ou na pasta de configurações do seu usuário. O arquivo guarda o local do último caderno e as
suas opções, nunca senhas, textos das páginas ou termos de busca.

### Criar um caderno

Na primeira vez, escolha **Novo Caderno** na mensagem de boas-vindas. Depois, use **Menu** >
**Novo Caderno...**

1. Escolha onde salvar o arquivo `.estrato`.
2. Digite a senha duas vezes. O medidor estima a força dela.
3. Dê um nome à senha, como "Pessoal". O nome também é criptografado.
4. Clique em **Criar**.

> **Se você esquecer todas as senhas e não tiver uma chave de recuperação, ninguém consegue abrir o
> caderno.** Gere uma chave logo depois de criar o caderno: veja
> [Senhas e chave de recuperação](#senhas-e-chave-de-recuperação).

### Abrir um caderno

Ao iniciar, o Estrato pede a senha do último caderno. Para abrir outro, clique ali em
**Abrir Outro Caderno...** ou use **Menu** > **Abrir Caderno...** Só um caderno fica aberto por vez.

Se alguém digitou senhas erradas desde a última abertura, o Estrato mostra quantas foram e quando
foi a última.

## A janela principal

- **Barra de ferramentas**, no topo: **Menu**, **Bloquear**, **Nova Página**, **Nova Subpágina**,
  **Buscar**, **Histórico** e **Editar**. Durante a edição, **Editar** vira **Commit** e aparecem ao
  lado o botão **Cancelar** e um campo para a mensagem do commit.
- **Árvore de páginas**, à esquerda. F9 esconde ou mostra. Páginas com rascunho ficam em negrito.
  Pare o mouse sobre uma página para ver quando ela foi criada e modificada.
- **Texto**, à direita. Os resultados de busca aparecem em um painel abaixo dele.
- **Barra de status**, embaixo: o modo (leitura ou edição), a linha e a coluna, quando a página foi
  modificada, a versão do caderno, o zoom e a última abertura do caderno. O nome do computador só
  aparece se ela foi em outro. Pare o mouse sobre a barra para ver tudo por inteiro.

Confira a última abertura de vez em quando: se não foi você, alguém pode saber a sua senha.

## Páginas

| Para | Faça isto |
| --- | --- |
| Criar uma página depois da selecionada | **Nova Página** ou Ctrl+N |
| Criar uma página dentro da selecionada | **Nova Subpágina** ou Ctrl+Shift+N |
| Renomear a página selecionada | F2, ou botão direito > **Renomear...** |
| Mover uma página para dentro de outra | Arraste-a até a outra página |
| Mover uma página para o nível principal | Arraste-a até o espaço vazio da árvore |
| Escolher o novo lugar em uma lista | Botão direito > **Mover para...** |
| Mudar a ordem das páginas | Ctrl+↑ e Ctrl+↓ na árvore |
| Mandar uma página para a Lixeira | Del na árvore, ou botão direito > **Mover para a Lixeira** |

Várias páginas podem ter o mesmo título. O Estrato pergunta antes de arrastar ou mudar a ordem. Para
desligar a pergunta, use **Preferências...**, opção
**Confirmar Antes de Arrastar ou Reordenar Páginas**.

Quando uma página com subpáginas vai para a Lixeira, você escolhe entre
**Mover Também para a Lixeira** e **Manter Aqui**. As subpáginas mantidas sobem um nível.

**Menu** > **Ordenar Páginas Alfabeticamente** muda só a exibição da árvore. A sua ordem fica guardada e
volta quando você desliga a opção. Com ela ligada, não dá para reordenar páginas.

## Escrever e fazer commit

As páginas sempre abrem só para leitura, para nada mudar por acidente.

1. Clique em **Editar** ou pressione Ctrl+E.
2. Escreva. Ctrl+D insere a data e a hora.
3. Se quiser, descreva a mudança no campo ao lado de **Commit**.
4. Clique em **Commit** ou pressione Ctrl+S. Enter no campo da mensagem também faz o commit.

Cada commit cria uma versão e volta para a leitura. Se o texto não mudou, nenhuma versão é criada.
Criar, renomear, mover e excluir páginas também criam versões, na hora.

### Sair sem fazer commit

Ao pressionar Esc, escolher outra página ou fechar o programa, o Estrato pergunta o que fazer com as
mudanças:

- **Commit**: salva como uma nova versão.
- **Manter Rascunho**: guarda para depois, sem criar versão.
- **Descartar**: joga as mudanças fora.
- **Cancelar**: continua editando.

O botão **Cancelar** da barra de ferramentas descarta as mudanças, depois de perguntar.

### Rascunhos

Durante a edição, o Estrato salva um rascunho criptografado a cada 5 segundos, mais ou menos, se o
texto mudou. Ele protege o seu trabalho de uma queda de energia e do bloqueio automático. Uma página
com rascunho mostra um aviso com **Commit**, **Continuar Editando** e **Descartar**. Cada página tem
no máximo um rascunho, e rascunhos não fazem parte do histórico.

**Menu** > **Commit de Todos os Rascunhos** faz o commit dos rascunhos de todas as páginas.

## Buscar e substituir

Abra a janela de busca com Ctrl+F (ou **Buscar**) para localizar, ou com Ctrl+H para substituir. Ela
continua aberta enquanto você trabalha no texto e tem quatro abas.

| Aba | O que faz |
| --- | --- |
| **Localizar** | Busca na página atual |
| **Substituir** | Substitui na página atual |
| **Localizar no Caderno** | Busca em várias páginas |
| **Substituir no Caderno** | Substitui em várias páginas, em uma única versão nova |

### Opções

| Opção | Efeito |
| --- | --- |
| **Diferenciar Maiúsculas** | "Nota" não encontra "nota" |
| **Palavra Inteira** | "nota" não encontra "anotação" |
| **Ignorar Acentos** | "acao" também encontra "ação". Ligada por padrão |
| **Dar a Volta** | Continua a partir da outra ponta da página. Ligada por padrão |
| **Só na Seleção** | **Contar**, **Localizar Todas** e **Substituir Todas** ficam dentro do texto selecionado |

### Modos de busca

- **Normal**: encontra o texto como foi digitado.
- **Estendido**: entende `\n` (quebra de linha), `\r`, `\t` (tabulação), `\xNN` e `\uNNNN`
  (caracteres pelo código hexadecimal) e `\\` (uma barra invertida).
- **Expressão Regular**: encontra padrões. Com **. Inclui Quebra de Linha**, o `.` também vale para
  quebras de linha. No texto novo, `$0` é tudo o que foi encontrado, `$1` a `$9` são os grupos e `$$`
  é um cifrão.

### Na página atual

- **Localizar Próxima** e **Localizar Anterior** vão de uma ocorrência a outra. **Contar** só conta,
  e **Localizar Todas** lista as ocorrências no painel de resultados.
- **Substituir** troca a ocorrência selecionada e vai para a próxima. **Substituir Todas** troca
  todas. Os dois entram na edição se você estava lendo, e nada é salvo até o commit. Ctrl+Z desfaz.

### No caderno

Em **Localizar no Caderno**, escolha onde buscar: **Página Atual**, **Página e Subpáginas** ou
**Caderno Inteiro**. Você também pode usar:

- **Incluir a Lixeira**, só com **Caderno Inteiro**;
- **Incluir Versões Antigas**, para encontrar textos que não estão mais nas páginas;
- **Só nos Títulos**, para buscar nos títulos atuais.

Pressione Esc ou clique em **Parar** para interromper a busca. Clique duas vezes em um resultado, ou
pressione Enter sobre ele, para abri-lo. Um resultado de versão antiga ou da Lixeira abre no
histórico da página. A busca não inclui rascunhos, só o texto com commit.

Em **Substituir no Caderno**, o botão **Visualizar...** lista as páginas que mudariam, com as
diferenças de cada uma. Desmarque as que quiser deixar de fora e confirme. Títulos, Lixeira, versões
antigas e páginas com rascunho não mudam. Para desfazer, restaure o caderno à versão anterior no
[histórico do caderno](#histórico-do-caderno).

### Termos de busca

A janela lembra os últimos 20 termos de cada tipo, criptografados dentro do caderno. **Menu** >
**Limpar Histórico de Buscas...** apaga os termos. Para não salvar mais, desligue
**Lembrar Termos de Busca** em **Preferências...**

## Histórico e Lixeira

Versões com commit nunca são apagadas. Restaurar uma versão antiga cria uma nova, então sempre dá
para voltar atrás.

### Histórico da página

Selecione uma página e clique em **Histórico**, ou pressione Ctrl+Shift+H. A lista mostra as versões
que mudaram o texto, da mais nova para a mais antiga. Para a versão selecionada:

- **Conteúdo** mostra o texto, e **Diferenças** mostra o que ela mudou: linhas vermelhas foram
  removidas, e linhas verdes foram adicionadas.
- **Comparar com a Atual** mostra a diferença para o texto de agora.
- **Copiar Texto** copia o texto para a área de transferência.
- **Restaurar Esta Versão** traz o texto de volta. O título não muda.

### Histórico do caderno

**Menu** > **Histórico do Caderno...** lista todas as mudanças do caderno. Filtre pelo tipo de
mudança ou por um texto da descrição ou da mensagem.

- **Diferenças**: o que a mudança fez em cada página.
- **Conteúdo**: a página como estava naquele momento.
- **Árvore**: o caderno inteiro como estava naquele momento. Escolha uma página para ler.
- **Restaurar o Caderno a Esta Versão**: traz o caderno inteiro de volta. Antes, o Estrato mostra
  quantas páginas mudam. Páginas criadas depois daquela versão vão para a Lixeira.

### A Lixeira

**Menu** > **Lixeira...** lista as páginas excluídas, a data e quantas subpáginas foram junto com
cada uma. **Restaurar** traz a página de volta com essas subpáginas. **Histórico da Página...**, ou
um clique duplo, abre as versões dela.

A Lixeira nunca é esvaziada, e as páginas nela continuam ocupando espaço no arquivo.

## Senhas e chave de recuperação

**Menu** > **Senhas...** gerencia até 8 senhas, contando as chaves de recuperação. Qualquer uma abre
o caderno. Toda mudança pede uma senha atual.

| Botão | O que faz |
| --- | --- |
| **Adicionar Senha...** | Adiciona mais uma senha |
| **Trocar Senha...** | Troca uma senha. As outras continuam como estão |
| **Remover...** | Remove uma senha. A última não pode ser removida |
| **Gerar Chave de Recuperação...** | Cria uma chave longa e aleatória que abre o caderno |
| **Trocar a Chave Mestra...** | Criptografa o caderno inteiro de novo, com outra chave |

**A chave de recuperação aparece uma única vez.** Anote em papel e guarde em um lugar seguro. Para
usá-la, digite-a no campo da senha. Maiúsculas, minúsculas, hifens e espaços não fazem diferença. Ela
não pode ser trocada: gere uma nova e remova a antiga.

### Se uma senha pode ter vazado

Trocar a senha não basta se alguém copiou o arquivo e o abriu.

1. Use **Trocar a Chave Mestra...** e digite a senha de cada item que quer manter. Os itens deixados
   em branco são removidos, inclusive a chave de recuperação.
2. Troque a senha que vazou, se você a manteve.
3. Gere uma nova chave de recuperação, se ela foi removida.
4. Apague os backups antigos e outras cópias do arquivo: eles ainda abrem com as senhas antigas.

## Bloqueio e bandeja

Bloquear tira o texto da janela e apaga as chaves da memória. Se você estiver editando, as mudanças
ficam guardadas como rascunho. O Estrato bloqueia:

- quando você clica em **Bloquear** ou pressiona Ctrl+L;
- depois de 10 minutos sem uso;
- quando você minimiza a janela;
- quando o computador é suspenso.

Os três últimos podem ser mudados em **Preferências...**, na aba **Segurança**.

A janela minimizada vai para a área de notificação, ao lado do relógio. Clique duas vezes no ícone
para trazê-la de volta, ou clique com o botão direito para ver **Abrir**, **Bloquear** e **Sair**.

Um caderno bloqueado continua aberto, então nenhum outro programa consegue usar o arquivo. Use
**Menu** > **Fechar Caderno** para liberá-lo.

## Backups

Um backup é uma cópia completa do caderno, ainda criptografada. Ele abre com as senhas que o caderno
tinha quando a cópia foi feita. O nome leva a data e a versão:
`Notas 2026-12-15 093000 #250.estrato`.

- **Manual:** **Menu** > **Fazer Backup Agora**.
- **Automático:** o Estrato faz um quando o caderno passa 100 versões do último backup. Uma falha
  aparece na barra de status, e ele tenta de novo depois do próximo commit.

Os backups vão para a pasta `Estrato Backups`, ao lado do caderno, e os 10 mais novos são mantidos.
Mude isso em **Preferências...**, na aba **Backup**. Uma pasta em outro disco protege melhor se o
disco falhar.

Para restaurar um backup, abra-o como qualquer caderno. Antes, copie-o para outra pasta e dê outro
nome a ele, para não se misturar com os backups.

## Verificar um caderno

**Menu** > **Verificar Integridade...** confere todas as versões e todos os objetos criptografados do
arquivo, sem mudar nada. Se aparecer algum problema, guarde uma cópia do arquivo como está e abra o
backup mais novo para ver se ele está íntegro. Objetos que nenhuma versão usa podem aparecer no
resultado e não são um problema.

## Preferências

**Menu** > **Preferências...** Nada muda até você clicar em **OK**.

| Aba | Opção | Padrão |
| --- | --- | --- |
| **Geral** | **Idioma:** vale depois de reiniciar o Estrato | **Idioma do Sistema** |
| | **Ordenar Páginas em Ordem Alfabética** | Desligada |
| | **Confirmar Antes de Arrastar ou Reordenar Páginas** | Ligada |
| | **Lembrar Termos de Busca** | Ligada |
| **Editor** | **Fonte:** e **Tamanho:** (6 a 72) | Consolas, 10 |
| | **Quebra de Linha Automática** | Ligada |
| | **Tamanho da Fonte da Árvore:** (0 = padrão do Windows) | 0 |
| **Segurança** | **Bloquear Após** um número de minutos sem uso (0 = nunca) | 10 |
| | **Bloquear ao Minimizar** | Ligada |
| | **Bloquear Quando o Computador Suspender** | Ligada |
| | **Minimizar para a Bandeja** | Ligada |
| | **Fechar para a Bandeja** | Desligada |
| | **Bloquear ao Fechar para a Bandeja** | Ligada |
| **Backup** | **Pasta de Backup:** (vazia = ao lado do caderno) | Vazia |
| | **Fazer Backup Automático a Cada** número de versões | Ligada, 100 |
| | **Manter as** cópias mais novas (0 = manter todas) | 10 |

Com **Fechar para a Bandeja** ligada, o botão X esconde a janela. Para encerrar o programa, use
**Menu** > **Sair** ou **Sair** no menu do ícone da bandeja.

## Atalhos de teclado e mouse

### Caderno e janela

| Atalho | Ação |
| --- | --- |
| Ctrl+L | Bloquear o caderno |
| F9 | Mostrar ou esconder a árvore de páginas |
| Ctrl+= ou Ctrl+Mais | Aumentar o zoom |
| Ctrl+Menos | Diminuir o zoom |
| Ctrl+0 | Voltar o zoom a 100% |
| Ctrl+roda do mouse sobre o texto | Aumentar ou diminuir o zoom |

O zoom vai de 50% a 400% e muda só o texto, não a árvore.

### Páginas

| Atalho | Ação |
| --- | --- |
| Ctrl+N | Nova página |
| Ctrl+Shift+N | Nova subpágina |
| Ctrl+Shift+H | Histórico da página |
| F2 (na árvore) | Renomear a página |
| Del (na árvore) | Mandar a página para a Lixeira |
| Ctrl+↑, Ctrl+↓ (na árvore) | Mover a página para cima ou para baixo |

### Texto

| Atalho | Ação |
| --- | --- |
| Ctrl+E | Editar a página |
| Ctrl+S | Fazer o commit |
| Enter (no campo da mensagem) | Fazer o commit |
| Esc | Sair da edição |
| Ctrl+D | Inserir a data e a hora, durante a edição |
| Ctrl+Z | Desfazer, durante a edição |
| Ctrl+X, Ctrl+C, Ctrl+V | Recortar, copiar e colar |
| Ctrl+←, Ctrl+→ | Palavra anterior ou próxima. Com Shift, seleciona |
| Clique duplo | Selecionar uma palavra |

### Busca

| Atalho | Ação |
| --- | --- |
| Ctrl+F | Localizar |
| Ctrl+H | Substituir |
| F3 | Próxima ocorrência |
| Shift+F3 | Ocorrência anterior |
| Enter, Shift+Enter (em **Localizar** e **Substituir**) | Próxima ocorrência ou anterior |
| Enter (em **Localizar no Caderno**) | Localizar todas |
| Enter (em **Substituir no Caderno**) | Visualizar as mudanças |
| Esc (na janela de busca) | Parar a busca ou fechar a janela |
| Enter (em um resultado) | Abrir o resultado |

## Linha de comando

O `estrato-cli.exe` trabalha com os mesmos arquivos do aplicativo. Feche o caderno no aplicativo
antes: só um programa pode ficar com ele aberto. As mensagens da ferramenta são em inglês.

```
estrato-cli <caderno> <comando> [argumentos]
```

Rode sem argumentos para ver uma ajuda curta. Todo comando pede a senha, que não aparece enquanto
você digita. Não existe opção para passar a senha no comando, porque outros programas conseguem ver
as linhas de comando.

Uma primeira sessão, no PowerShell, a partir da pasta do programa:

```powershell
.\estrato-cli.exe notas.estrato init
.\estrato-cli.exe notas.estrato add - "Compras" --from lista.txt
.\estrato-cli.exe notas.estrato tree
.\estrato-cli.exe notas.estrato cat Compras
```

### Como indicar uma página

Onde o comando pede uma `<página>`, use o título exato ou o começo do id, com pelo menos 4
caracteres. O `tree` mostra os 8 primeiros caracteres de cada id:

```
[3ed46ea0] Compras
[8c893025] Trabalho
  [92878698] Ideias
```

Escreva entre aspas os títulos com espaços. Se duas páginas têm o mesmo título, use o id. Onde o
comando pede um `<pai>`, `-` é o nível principal. As posições começam em 0, então 0 é a primeira
página.

### Como fornecer texto

`--from <arquivo>` lê o texto de um arquivo UTF-8, que não é alterado. `--from -` lê da entrada
padrão. Quando a entrada vem de outro programa, e não do teclado, a primeira linha precisa ser a
senha, e os comandos que pedem mais de uma senha leem uma linha para cada.

### Caderno

| Comando | O que faz |
| --- | --- |
| `init` | Cria o caderno. Pede a senha nova, duas vezes, e o nome dela |
| `info` | Mostra o arquivo, a versão do formato, o número de senhas e de commits e a abertura anterior |
| `verify` | Confere a integridade do arquivo |
| `activity [-n N]` | Mostra os últimos N registros do log de atividades (30, se você não informar) |

O log registra aberturas, bloqueios, edições, commits, mudanças de senha e backups, com a hora e o
nome do computador. Ele é criptografado e nunca guarda títulos ou textos. O aplicativo alimenta esse
log, mas só a linha de comando o mostra.

### Páginas na linha de comando

| Comando | O que faz |
| --- | --- |
| `tree` | Lista as páginas. `*` marca uma página com rascunho |
| `cat <página>` | Mostra o texto de uma página |
| `add <pai> <título> [--from <arquivo>]` | Cria uma página, vazia ou com texto |
| `edit <página> --from <arquivo> [-m <mensagem>]` | Substitui o texto inteiro de uma página |
| `rename <página> <título>` | Muda o título |
| `mv <página> <pai> [posição]` | Move uma página para dentro de outra, ou para o nível principal com `-` |
| `reorder <página> <posição>` | Muda a posição entre as páginas do mesmo nível |
| `rm <página> [--keep-children]` | Manda uma página para a Lixeira. Com `--keep-children`, as subpáginas ficam |
| `trash` | Lista a Lixeira |
| `restore <página>` | Traz uma página de volta da Lixeira |

### Histórico

| Comando | O que faz |
| --- | --- |
| `log [--page <página>] [--kind <tipo>] [-n N]` | Lista os commits, do mais novo para o mais antigo |
| `show <número>` | Mostra um commit |
| `versions <página>` | Lista os commits que mudaram o texto de uma página |
| `revert <página> <número>` | Traz de volta o texto que a página tinha naquele commit |

Os tipos são `create`, `edit`, `rename`, `move`, `reorder`, `delete`, `restore`, `revert`, `replace`
e `restore_notebook`.

### Rascunhos na linha de comando

| Comando | O que faz |
| --- | --- |
| `drafts` | Lista as páginas com rascunho |
| `draft save <página> --from <arquivo>` | Salva um rascunho, sem criar versão |
| `draft show <página>` | Mostra o rascunho |
| `draft discard <página>` | Joga o rascunho fora |
| `commit-drafts [-m <mensagem>]` | Faz o commit de todos os rascunhos |

### Senhas

Estes comandos pedem uma senha atual de novo.

| Comando | O que faz |
| --- | --- |
| `slots` | Lista as senhas, com o número, o tipo e o nome de cada uma |
| `passwd` | Troca uma senha |
| `slot add <nome>` | Adiciona uma senha |
| `slot rm <número>` | Remove uma senha |
| `recovery` | Cria uma chave de recuperação e a mostra uma única vez |
| `rekey <número> [<número> ...]` | Troca a chave mestra e mantém só as senhas listadas |

**O `rekey` remove todas as senhas que não estão na lista**, inclusive chaves de recuperação.

### Códigos de saída

| Código | Significado |
| --- | --- |
| 0 | Sucesso |
| 1 | Erro, como senha errada ou página não encontrada |
| 2 | O `verify` encontrou problemas |

Buscar, substituir no caderno, restaurar o caderno inteiro e fazer backups são recursos só do
aplicativo.

## Dúvidas e problemas

**Esqueci a senha.** Use outra senha do caderno ou a chave de recuperação. Sem nenhuma delas, o
caderno não pode ser aberto.

**"O caderno já está aberto em outra janela ou programa."** Feche-o no outro programa com **Menu** >
**Fechar Caderno**. Bloquear não basta.

**A janela sumiu.** Ela deve estar na área de notificação, ao lado do relógio. O Windows pode esconder
o ícone atrás da setinha. Abrir o Estrato de novo também traz a janela de volta.

**Posso apagar algo de vez?** Não. Todas as versões continuam no caderno, então não escreva nele nada
que talvez precise apagar depois. Só a lista de termos de busca pode ser apagada.

**Posso deixar o caderno em uma pasta sincronizada?** O arquivo é criptografado, mas o Estrato não
junta mudanças feitas em dois computadores. Feche o caderno e espere a sincronização terminar antes de
abri-lo no outro.

**O caderno foi atualizado.** Quando um Estrato mais novo abre um arquivo antigo, ele o converte e
guarda ao lado uma cópia do anterior, ainda criptografada. Versões mais antigas do Estrato não abrem o
arquivo convertido.

**O que dá para ver no arquivo sem a senha?** Veja a seção Security do [README](../README.md), em
inglês. O formato exato está em [FORMAT.md](FORMAT.md), também em inglês.

## Estrato no Linux

A versão para Linux é experimental. Ela abre os mesmos cadernos da versão para Windows, e este manual
vale para ela, com as diferenças abaixo.

### Instalar no Linux

É preciso um sistema de 64 bits (x86_64).

1. Instale as bibliotecas. No Debian 13 ou no Ubuntu 25.10:

   ```
   sudo apt install libqt6pas6 libsqlite3-0
   ```

   Em outras distribuições, procure os pacotes que têm `libQt6Pas.so.6` e `libsqlite3.so.0`. O Ubuntu
   24.04 não tem o primeiro. A ferramenta de linha de comando só precisa do segundo.
2. Extraia o pacote:

   ```
   tar -xzf estrato-1.1.0-linux-x86_64.tar.gz
   ```

3. Rode `./estrato` na pasta nova, ou `./estrato-cli` para a linha de comando.

### Diferenças

- **O caderno não é bloqueado quando o computador é suspenso.** Bloqueie com Ctrl+L ou conte com o
  bloqueio depois de alguns minutos sem uso.
- **Minimizar para a Bandeja** vem desligada. Ligue só se o seu ambiente mostra ícones na bandeja: sem
  eles, não há como trazer a janela de volta.
- O Estrato pode ser aberto duas vezes, mas cada caderno só abre em uma janela por vez.
- As chaves na memória não são protegidas contra gravação na área de troca (swap).
- O clique duplo e Ctrl+← e Ctrl+→ seguem as regras do Qt para achar palavras.
- Em uma janela estreita, a barra de status deixa de fora o que não cabe. Pare o mouse sobre ela para
  ver tudo.
