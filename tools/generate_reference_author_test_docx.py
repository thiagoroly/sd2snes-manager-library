from pathlib import Path

from docx import Document


OUTPUT_DIR = Path("docs") / "test-fixtures"


SAFE_REFERENCES = [
    "João da Silva. Educação digital em rede. São Paulo: Editora Horizonte, 2024.",
    "José Carlos de Almeida Filho. Leitura crítica em ambientes virtuais. Rio de Janeiro: Editora Saber, 2023.",
    "Silva, Maria Clara. Curadoria editorial assistida por IA. Porto Alegre: Letras do Sul, 2022.",
    "Ana Beatriz Costa. Mediação pedagógica em plataformas híbridas. Recife: Editora Ponte, 2021.",
    "L. R. Castro. Indicadores de permanência estudantil. Belo Horizonte: Pesquisa Aberta, 2020.",
    "João da Silva et al. Aprendizagem ativa com suporte digital. Curitiba: Caderno Acadêmico, 2022.",
]

AMBIGUOUS_REFERENCES = [
    "Maria de Souza e Silva. Formação leitora em contextos híbridos. São Paulo: Editora Horizonte, 2021.",
    "PEREIRA, M. L. (org.). Tecnologias na escola contemporânea. São Paulo: Editora Horizonte, 2021.",
    "João do Carmo Neto e Silva. Oficina de práticas editoriais. Campinas: Editora Trama, 2020.",
    "Rosa Maria do Vale e Costa. Materialidades da leitura escolar. Salvador: Editora Verbo, 2019.",
    "Lia (pseud.). Poéticas digitais na educação básica. Florianópolis: Mar Aberto, 2022.",
    "Marcos de. Escrita acadêmica e repertório. Fortaleza: Editora Norte, 2023.",
]

ALL_CASES_REFERENCES = [
    "João da Silva. Educação digital em rede. São Paulo: Editora Horizonte, 2024.",
    "José Carlos de Almeida Filho. Leitura crítica em ambientes virtuais. Rio de Janeiro: Editora Saber, 2023.",
    "Silva, Maria Clara. Curadoria editorial assistida por IA. Porto Alegre: Letras do Sul, 2022.",
    "L. R. Castro. Indicadores de permanência estudantil. Belo Horizonte: Pesquisa Aberta, 2020.",
    "João da Silva et al. Aprendizagem ativa com suporte digital. Curitiba: Caderno Acadêmico, 2022.",
    "João da Silva; Ana Beatriz Costa. Projetos editoriais colaborativos. São Paulo: Editora Horizonte, 2024.",
    "Maria de Souza e Silva. Formação leitora em contextos híbridos. São Paulo: Editora Horizonte, 2021.",
    "PEREIRA, M. L. (org.). Tecnologias na escola contemporânea. São Paulo: Editora Horizonte, 2021.",
    "João do Carmo Neto e Silva. Oficina de práticas editoriais. Campinas: Editora Trama, 2020.",
    "Rosa Maria do Vale e Costa. Materialidades da leitura escolar. Salvador: Editora Verbo, 2019.",
    "Lia (pseud.). Poéticas digitais na educação básica. Florianópolis: Mar Aberto, 2022.",
    "Marcos de. Escrita acadêmica e repertório. Fortaleza: Editora Norte, 2023.",
    "João da Silva; Maria de Souza e Silva. Autoria coletiva em ambientes digitais. Recife: Editora Ponte, 2022.",
    "Instituto Nacional de Estudos Educacionais. Panorama da permanência estudantil. Brasília: INEP, 2024.",
]

CASE_SUFFIX_ET_AL_REFERENCES = [
    "JOÃO DA SILVA. Educação digital em caixa alta. São Paulo: Editora Horizonte, 2024.",
    "joão da silva. Educação digital em caixa baixa. São Paulo: Editora Horizonte, 2024.",
    "Silva, maria clara. Curadoria editorial em autoria invertida. Porto Alegre: Letras do Sul, 2022.",
    "silva, MARIA CLARA. Curadoria editorial em caixa mista. Porto Alegre: Letras do Sul, 2022.",
    "João da Silva Neto. Mediação pedagógica com sufixo neto. Recife: Editora Ponte, 2021.",
    "JOÃO DA SILVA NETO. Mediação pedagógica com sufixo neto em caixa alta. Recife: Editora Ponte, 2021.",
    "Ana Beatriz Costa Junior. Projetos editoriais com sufixo junior. Curitiba: Caderno Acadêmico, 2022.",
    "Ana Beatriz Costa Júnior. Projetos editoriais com sufixo júnior. Curitiba: Caderno Acadêmico, 2022.",
    "José Carlos de Almeida Filho. Leitura crítica com sufixo filho. Rio de Janeiro: Editora Saber, 2023.",
    "JOSÉ CARLOS DE ALMEIDA FILHO. Leitura crítica com sufixo filho em caixa alta. Rio de Janeiro: Editora Saber, 2023.",
    "Maria Clara de Souza et al. Aprendizagem ativa com et al. São Paulo: Editora Horizonte, 2024.",
    "MARIA CLARA DE SOUZA NETO et al. Aprendizagem ativa com neto e et al. São Paulo: Editora Horizonte, 2024.",
    "Ana Beatriz Costa Junior et al. Aprendizagem ativa com junior e et al. Curitiba: Caderno Acadêmico, 2022.",
    "José Carlos de Almeida Filho et al. Aprendizagem ativa com filho e et al. Rio de Janeiro: Editora Saber, 2023.",
    "João da Silva; Ana Beatriz Costa Junior; José Carlos de Almeida Filho et al. Autoria múltipla com sufixos e et al. São Paulo: Editora Horizonte, 2024.",
]

REAL_REFERENCES = [
    "BEER, Ferdinand P.; JOHNSTON Jr., E. Russell; MAZUREK, David F. Resistência dos materiais. 6. ed. Porto Alegre: AMGH, 2015.",
    "HIBBELER, Russell Charles. Resistência dos materiais. 10. ed. São Paulo, SP: Pearson, 2018. E-book.",
    "FREEDMAN, R. A.; YOUNG, H. D. Física III: eletromagnetismo. São Paulo: Addison Wesley, 2009. E-book.",
    "YOUNG, H. D.; FREEDMAN, R. A. Física III: Eletromagnetismo. 14. ed. São Paulo: Pearson Education do Brasil, 2016.",
    "KNIGHT, R. D. Física 3: Uma abordagem estratégica. Porto Alegre: Bookman, 2009. E-book.",
    "G. N. Hounsfield, “Radiography”. Estados Unidos da América Patente US4115698 (A), 19 09 1978.",
    "G. T. Herman, Fundamentals of computerized tomography: Image reconstruction from projection, Springer, 2009.",
    "C. H. Mesquita, C. C. Dantas, F. E. Costa, D. V. S. Carvalho, T. Madi Filho, P. A. S. Vasquez e M. M. Hamada, “Development of a fourth generation industrial tomography for multiphase systems analysis,” em IEEE Nuclear Science Symposuim & Medical Imaging Conference 2010, Knoxville, 2010.",
    "C. H. Mesquita, P. A. V. Salvador, W. A. P. Calvo, L. A. Marcato, D. V. S. Carvalho, R. A. Santos e M. M. Hamada, “Multi-Source Third Generation Computed Tomography for Industrial Multiphase Flows Applications,” em IEEE Conference, 2011, Valência, 2011.",
    "V. C. Ambiel, Estudos de arqueologia forense aplicados aos remanescentes humanos dos primeiros imperadores do Brasil depositados no Monumento à Independência, Dissertação de mestrado ed., São Paulo: USP, 2013.",
    "TV USP, “Universo IPEN 7 CRPq Centro do Reator de Pesquisas,” TV USP, 22 05 2015. [Online]. Available: https://www.youtube.com/watch?v=cfZZLHaVwkQ. [Acesso em 02 05 2018].",
    "S. Khaweerat, W. Ratanatongchai, S. Wonglee e B. Schilinger, “The Early Stage of Neutron Tomography for Cultural Heritage Study in Thailand,” Physics Procedia, vol. 88, pp. 123 - 127, 2017.",
    "Vatican Museums, “Under the surface: Dual Energy Computed Axial Tomography,” Vatican Museums, 01 09 2015. [Online]. Available: http://www.vatican-patrons.org/dual-energy-computed-axial-tomography-2198. [Acesso em 2018 05 02].",
    "F. Casali, “X-Ray Digital radiography and Computed Tomography for Cultural Heritage,” Archeometriai Mühely, pp. 24 - 28, 2016.",
    "R. T. LOPES, Tomografia computadorizada em testes não destrutivos, Tese de doutorado ed., Rio de Janeiro: UFRJ, 1988.",
]


def build_document(title: str, intro: str, references: list[str], path: Path) -> None:
    doc = Document()
    doc.add_heading(title, level=0)
    doc.add_paragraph(intro)
    doc.add_paragraph(
        "Este documento foi criado para homologação da fase 14-A (autor pessoa física) do fluxo REFERENCES."
    )
    doc.add_heading("Referências", level=1)
    for ref in references:
        doc.add_paragraph(ref)
    doc.save(path)


def build_performance_references() -> list[str]:
    refs: list[str] = []
    for cycle in range(1, 21):
        refs.extend([
            f"João da Silva. Educação digital em rede {cycle}. São Paulo: Editora Horizonte, 2024.",
            f"José Carlos de Almeida Filho. Leitura crítica em ambientes virtuais {cycle}. Rio de Janeiro: Editora Saber, 2023.",
            f"Silva, Maria Clara. Curadoria editorial assistida por IA {cycle}. Porto Alegre: Letras do Sul, 2022.",
            f"Ana Beatriz Costa. Mediação pedagógica em plataformas híbridas {cycle}. Recife: Editora Ponte, 2021.",
            f"Maria de Souza e Silva. Formação leitora em contextos híbridos {cycle}. São Paulo: Editora Horizonte, 2021.",
            f"PEREIRA, M. L. (org.). Tecnologias na escola contemporânea {cycle}. São Paulo: Editora Horizonte, 2021.",
        ])
    return refs


def main() -> None:
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)

    build_document(
        "Fase 14-A - Casos Seguros",
        "Conjunto pequeno com autorias pessoais que a heurística pode normalizar com segurança.",
        SAFE_REFERENCES,
        OUTPUT_DIR / "references-14a-safe-authors.docx",
    )

    build_document(
        "Fase 14-A - Casos Ambíguos",
        "Conjunto pequeno com autorias que devem permanecer apenas como diagnóstico editorial.",
        AMBIGUOUS_REFERENCES,
        OUTPUT_DIR / "references-14a-ambiguous-authors.docx",
        )

    build_document(
        "Fase 14-A - Carga e Reprodutibilidade",
        "Conjunto ampliado com repetições controladas para medir tempo, estabilidade e comportamento reprodutível.",
        build_performance_references(),
        OUTPUT_DIR / "references-14a-load-repro.docx",
    )

    build_document(
        "Fase 14-A - Todos os Cenários",
        "Conjunto único com casos seguros, conferência editorial, pseudônimo, et al., autoria invertida, iniciais, autoria institucional e referências reais.",
        ALL_CASES_REFERENCES + REAL_REFERENCES,
        OUTPUT_DIR / "references-14a-all-cases.docx",
    )

    build_document(
        "Fase 14-A - Caixa, Sufixos e Et Al.",
        "Conjunto focado em caixa alta/baixa nos nomes, grau de parentesco no sobrenome e uso de et al.",
        CASE_SUFFIX_ET_AL_REFERENCES,
        OUTPUT_DIR / "references-14a-case-suffix-et-al.docx",
    )

    build_document(
        "Fase 14-A - Referências Reais",
        "Conjunto com referências reais em estilos variados para testar limites de autoria pessoa física, múltiplos autores, iniciais, sufixos e entradas não ABNT.",
        REAL_REFERENCES + ALL_CASES_REFERENCES,
        OUTPUT_DIR / "references-14a-real-references.docx",
    )


if __name__ == "__main__":
    main()
