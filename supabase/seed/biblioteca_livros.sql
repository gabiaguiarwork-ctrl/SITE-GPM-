-- =====================================================================
-- Biblioteca GPM · catálogo inicial (lista do Eduardo Pitombo Mesquita)
-- Rodar no SQL Editor DEPOIS da 0013. Pode rodar de novo: não duplica nem
-- sobrescreve o que a equipe já tiver editado no painel.
-- Os 12 livros entram como RASCUNHO, sem capa e sem link: a equipe completa
-- capa e link da Amazon no painel (aba Biblioteca) e publica.
-- =====================================================================
insert into public.livros (id, ordem, titulo, autor, palavra, categoria, descricao, publicado) values
('b1b10000-0000-4000-8000-000000000001', 10, 'O Gestor Eficaz', 'Peter Drucker', 'Contribuição', 'Eficácia e método',
 'Drucker mostra que eficácia não é talento: é um conjunto de práticas que se aprende. O gestor eficaz controla o próprio tempo, pergunta “qual é a minha contribuição?” antes de “qual é o meu cargo?”, constrói sobre forças em vez de corrigir fraquezas, concentra-se em poucas prioridades e decide com método.', false),
('b1b10000-0000-4000-8000-000000000002', 20, 'A Meta', 'Eliyahu Goldratt', 'Restrição', 'Eficácia e método',
 'Um romance industrial: um gerente de fábrica tem 90 dias para salvar a planta. A lição é a Teoria das Restrições — todo sistema tem um gargalo, e melhorar qualquer coisa que não seja o gargalo é ilusão de produtividade.', false),
('b1b10000-0000-4000-8000-000000000003', 30, 'Gerenciamento da Rotina do Trabalho do Dia a Dia', 'Vicente Falconi', 'Rotina', 'Eficácia e método',
 'Falconi traduz qualidade total para a realidade brasileira: padronizar o que funciona, medir com indicadores, tratar anomalias com PDCA e só depois melhorar. Empresa que não domina a rotina não tem base para crescer.', false),
('b1b10000-0000-4000-8000-000000000004', 40, 'Os 5 Desafios das Equipes', 'Patrick Lencioni', 'Confiança', 'Equipes e cultura',
 'Uma fábula curta sobre um time executivo disfuncional: sem confiança não há conflito saudável; sem conflito não há compromisso; sem compromisso ninguém cobra ninguém; sem cobrança o resultado coletivo some atrás dos resultados individuais.', false),
('b1b10000-0000-4000-8000-000000000005', 50, '$100M Offers', 'Alex Hormozi', 'Resultado', 'Mercado',
 'Hormozi desmonta a ideia de competir por preço: uma oferta vale pelo resultado que promete, pela probabilidade percebida de entrega, pelo tempo até o resultado e pelo esforço exigido do cliente.', false),
('b1b10000-0000-4000-8000-000000000006', 60, 'Empresas Feitas para Vencer', 'Jim Collins', 'Disciplina', 'Equipes e cultura',
 'Collins pesquisou empresas que saíram do bom para o excelente e encontrou padrões pouco glamorosos: líderes humildes e obstinados, primeiro as pessoas certas e depois a estratégia, encarar os fatos brutais. Excelência é consistência disciplinada, não iniciativa heroica.', false),
('b1b10000-0000-4000-8000-000000000007', 70, 'O Lado Difícil das Situações Difíceis', 'Ben Horowitz', 'Coragem', 'Decisão e risco',
 'Sem teoria bonita, sobre demitir, reestruturar, decidir sem informação suficiente e liderar quando tudo está dando errado. A distinção central é entre o líder de tempo de paz e o líder de tempo de guerra.', false),
('b1b10000-0000-4000-8000-000000000008', 80, 'Rápido e Devagar', 'Daniel Kahneman', 'Viés', 'Decisão e risco',
 'Dois modos de pensar: o rápido, intuitivo e cheio de atalhos, e o lento, deliberado e cansativo. A maior parte dos erros de gestão vem do primeiro disfarçado de segundo. Um livro para aprender a desconfiar da própria certeza antes de uma decisão cara.', false),
('b1b10000-0000-4000-8000-000000000009', 90, 'Arriscando a Própria Pele', 'Nassim Taleb', 'Responsabilidade', 'Decisão e risco',
 'Ninguém deveria decidir sem arcar com as consequências da decisão. Quem tem pele em jogo aprende; quem transfere o risco para os outros engana. Um livro sobre ética e sobre desenho de incentivos ao mesmo tempo.', false),
('b1b10000-0000-4000-8000-000000000010', 100, 'Meditações', 'Marco Aurélio', 'Domínio', 'Caráter',
 'O diário de um imperador romano escrito para si mesmo. A ideia central do estoicismo: distinguir o que depende de nós do que não depende e investir energia só no primeiro. Treino de serenidade com responsabilidade — não indiferença, domínio de si.', false),
('b1b10000-0000-4000-8000-000000000011', 110, 'Em Busca de Sentido', 'Viktor Frankl', 'Sentido', 'Caráter',
 'Frankl, psiquiatra, sobreviveu a campos de concentração e observou que resistiam melhor os que tinham um “para quê”. O ser humano suporta quase qualquer “como” se tiver um porquê — e pessoas se mobilizam por sentido no trabalho que fazem.', false),
('b1b10000-0000-4000-8000-000000000012', 120, 'Ética a Nicômaco', 'Aristóteles', 'Hábito', 'Caráter',
 'Qual é o fim da vida humana? A felicidade como vida virtuosa. E virtude não é saber o que é certo — é hábito, construído pela repetição até virar caráter, sempre no meio-termo entre dois vícios. O que fazemos repetidas vezes, nos tornamos.', false)
on conflict (id) do nothing;

select ordem, titulo, autor, palavra, categoria, publicado from public.livros order by ordem;
