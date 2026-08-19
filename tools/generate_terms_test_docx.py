from pathlib import Path

from docx import Document


OUTPUT_DIR = Path("docs") / "test-fixtures"


def add_checklist(doc: Document, items: list[str]) -> None:
    doc.add_heading("Checklist esperado", level=1)
    for item in items:
        doc.add_paragraph(item, style="List Bullet")


def build_document(title: str, intro: str, paragraphs: list[str], checklist: list[str], path: Path) -> None:
    doc = Document()
    doc.add_heading(title, level=0)
    doc.add_paragraph(intro)
    doc.add_paragraph(
        "Documento sintético para regressão manual da funcionalidade TERMS (Diversidade e Inclusão)."
    )
    doc.add_heading("Texto-base", level=1)
    for paragraph in paragraphs:
        doc.add_paragraph(paragraph)
    add_checklist(doc, checklist)
    doc.save(path)


def main() -> None:
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)

    build_document(
        "TERMS 01 - Referente nao humano",
        "Valida que pronomes nao sejam neutralizados como pessoa quando retomam conceito, processo, objeto ou instituicao.",
        [
            "Para muitos que vem do mercado, o planejamento parece sinonimo de burocracia. Mas, na educacao, ele e o ato de pensar o ensino com intencao.",
            "O curriculo precisa dialogar com o territorio. Quando ele ignora a realidade local, perde forca pedagogica.",
            "O processo avaliativo deve ser transparente. Se ele gera medo, compromete a aprendizagem.",
            "A instituicao publica tem papel central na oferta de cursos tecnicos. Quando ela se afasta da comunidade, surgem barreiras de acesso.",
            "O laboratorio foi reorganizado para ampliar a seguranca. Depois disso, ele passou a apoiar melhor as atividades praticas.",
        ],
        [
            "Nenhum caso de 'ele' ou 'ela' deve virar 'a pessoa', 'a pessoa docente' ou equivalente.",
            "Se houver ajuste, ele deve manter o referente original, como 'o planejamento', 'o curriculo' ou 'a instituicao'.",
            "A revisao nao deve mexer em palavras vizinhas quando a troca for localizada.",
        ],
        OUTPUT_DIR / "terms-01-referente-nao-humano.docx",
    )

    build_document(
        "TERMS 02 - Pronomes plurais e fronteira de palavra",
        "Valida que ocorrencias em 'eles' e 'elas' nao sejam capturadas por trecho parcial como 'el'.",
        [
            "Os estudantes chegam com repertorios diversos. Eles observam com cuidado quando a atividade faz sentido.",
            "As cursistas relataram inseguranca inicial, mas elas ganharam autonomia ao longo do modulo.",
            "Muitos tecnicos dominam o conteudo, mas eles ainda precisam desenvolver estrategias didaticas.",
            "As docentes planejaram uma sequencia integrada e elas revisaram cada etapa com a turma.",
            "Eles nao precisam de respostas prontas; eles precisam de desafios bem mediados.",
        ],
        [
            "O resultado final nao pode gerar artefatos como 'elos estudantes', 'elas pessoas' ou sobras de palavra equivalentes.",
            "Se houver troca localizada, o originalSnippet deve respeitar a fronteira completa do pronome.",
            "As palavras ao redor do pronome devem permanecer intactas.",
        ],
        OUTPUT_DIR / "terms-02-pronomes-plurais-fronteira.docx",
    )

    build_document(
        "TERMS 03 - Regressao mista de diversidade",
        "Combina casos validos de linguagem inclusiva com os cenarios que nao podem ser neutralizados de forma indevida.",
        [
            "O aluno aprende melhor quando encontra sentido no que estuda.",
            "O professor pode atuar como mediador em projetos integradores.",
            "O educador precisa escutar antes de intervir.",
            "O planejamento e uma ferramenta viva. Quando ele dialoga com a realidade, fortalece a pratica docente.",
            "A metodologia nao e neutra. Quando ela desconsidera o contexto, cria distancia entre teoria e pratica.",
            "Os estudantes trazem experiencia de trabalho, e eles valorizam atividades conectadas ao cotidiano profissional.",
        ],
        [
            "Substituicoes como 'aluno' para 'estudante' e 'professor' para 'docente' podem ser aceitas se mantiverem sentido e fluidez.",
            "Trechos com 'ele' ou 'ela' referindo-se a conceito, metodologia ou planejamento nao podem virar expressao com 'pessoa'.",
            "Nao pode haver artefato de diff parcial em pronomes plurais, como 'elos estudantes'.",
        ],
        OUTPUT_DIR / "terms-03-regressao-mista.docx",
    )


if __name__ == "__main__":
    main()
