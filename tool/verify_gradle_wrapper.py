"""Verify the Android Wrapper files before executing Gradle."""

from hashlib import sha256
from pathlib import Path


android = Path(__file__).resolve().parents[1] / "android"
expected_files = {
    "gradle/wrapper/gradle-wrapper.jar": (
        "621008afc4f5d59357fcf06ffa644dd5aade5e091bdc363742710445f73cdaf8"
    ),
    "gradlew": "e01b5c97892572c82405c02b96a3382379100e7d825ce7c48883d95c26928750",
    "gradlew.bat": "ad2fac6060c5b929bed15d428e09483e52747d0120874346861ad4ec324af64c",
}
expected_properties = {
    "distributionBase": "GRADLE_USER_HOME",
    "distributionPath": "wrapper/dists",
    "zipStoreBase": "GRADLE_USER_HOME",
    "zipStorePath": "wrapper/dists",
    "distributionUrl": r"https\://services.gradle.org/distributions/gradle-9.9.2-bin.zip",
    "distributionSha256Sum": "971fcd7150ca4ba04852c0b2ca0d2d0ab9468e14b03473eab19528809914c76b",
    "networkTimeout": "10000",
    "validateDistributionUrl": "true",
}


def verify() -> None:
    for name, expected in expected_files.items():
        data = (android / name).read_bytes()
        if not name.endswith(".jar"):
            data = data.replace(b"\r\n", b"\n")
        if sha256(data).hexdigest() != expected:
            raise SystemExit(f"Gradle Wrapper digest mismatch: {name}")
    path = android / "gradle/wrapper/gradle-wrapper.properties"
    lines = path.read_text(encoding="ascii").splitlines()
    expected = [f"{key}={value}" for key, value in expected_properties.items()]
    if sorted(lines) != sorted(expected):
        raise SystemExit("Gradle Wrapper configuration differs from the verified pin")


if __name__ == "__main__":
    verify()
    print("Verified Gradle 9.9.2 Wrapper files and distribution checksum pin")
