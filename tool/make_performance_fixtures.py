"""Create deterministic, synthetic Porta benchmark fixtures."""
import argparse
import random
import struct
import zlib
from pathlib import Path


def png(size):
    random_source = random.Random(size)
    pixels = b"".join(
        b"\0" + random_source.randbytes(size * 3) for _ in range(size)
    )

    def chunk(kind, payload):
        return (
            struct.pack(">I", len(payload))
            + kind
            + payload
            + struct.pack(">I", zlib.crc32(kind + payload))
        )

    header = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", header)
        + chunk(b"IDAT", zlib.compress(pixels, level=1))
        + chunk(b"IEND", b"")
    )


def pdf(page_count):
    pages = " ".join(f"{4 + 2 * i} 0 R" for i in range(page_count))
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        f"<< /Type /Pages /Kids [ {pages} ] /Count {page_count} >>".encode(),
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]
    for i in range(page_count):
        objects.append(
            f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] "
            f"/Resources << /Font << /F1 3 0 R >> >> /Contents {5 + 2 * i} 0 R >>"
            .encode()
        )
        text = f"BT /F1 18 Tf 50 730 Td (Porta benchmark page {i + 1}) Tj ET".encode()
        objects.append(f"<< /Length {len(text)} >>\nstream\n".encode() + text + b"\nendstream")

    output = bytearray(b"%PDF-1.4\n")
    offsets = []
    for i, body in enumerate(objects, 1):
        offsets.append(len(output))
        output.extend(f"{i} 0 obj\n".encode() + body + b"\nendobj\n")
    xref = len(output)
    output.extend(f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode())
    output.extend(b"".join(f"{offset:010d} 00000 n \n".encode() for offset in offsets))
    output.extend(
        f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n"
        .encode()
    )
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="Temporary fixture directory")
    output = parser.parse_args().output
    output.mkdir(parents=True, exist_ok=True)
    line = b"Porta performance fixture. Readable local text and line wrapping.\n"
    for name, size, text_bytes, pages in (
        ("small", 96, 1024, 2),
        ("medium", 1024, 64 * 1024, 40),
        ("large", 2048, 448 * 1024, 320),
    ):
        (output / f"{name}.png").write_bytes(png(size))
        text = (line * (text_bytes // len(line) + 1))[:text_bytes]
        (output / f"{name}.txt").write_bytes(text)
        (output / f"{name}.pdf").write_bytes(pdf(pages))


if __name__ == "__main__":
    main()
