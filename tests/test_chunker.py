import pytest

from vaalikone.ingest.chunker import chunk_text


def test_chunk_basic():
    text = " ".join(f"word{i}" for i in range(1000))
    chunks = chunk_text(text, chunk_size=500, overlap=50)
    assert len(chunks) >= 2
    assert chunks[0]["index"] == 0
    assert chunks[1]["index"] == 1
    # Check overlap exists
    words_0 = set(chunks[0]["text"].split()[-50:])
    words_1 = set(chunks[1]["text"].split()[:50])
    assert len(words_0 & words_1) > 0


def test_chunk_short_text():
    text = "This is a short text"
    chunks = chunk_text(text, chunk_size=500, overlap=50)
    assert len(chunks) == 1
    assert chunks[0]["text"] == text


def test_chunk_empty():
    chunks = chunk_text("", chunk_size=500, overlap=50)
    assert len(chunks) == 0


@pytest.mark.parametrize("chunk_size,overlap", [(50, 50), (50, 60), (0, 0), (10, -1)])
def test_chunk_invalid_overlap_raises(chunk_size, overlap):
    # overlap >= chunk_size jäi aiemmin ikuiseen silmukkaan
    with pytest.raises(ValueError):
        chunk_text("yksi kaksi kolme", chunk_size=chunk_size, overlap=overlap)


def test_chunk_max_valid_overlap_terminates():
    text = " ".join(f"w{i}" for i in range(10))
    chunks = chunk_text(text, chunk_size=3, overlap=2)
    assert len(chunks) == 10
    assert chunks[1]["text"] == "w1 w2 w3"
