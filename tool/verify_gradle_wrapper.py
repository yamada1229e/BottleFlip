"""Verify the Android Wrapper files before executing Gradle."""

from hashlib import sha256
from pathlib import Path


root = Path(__file__).resolve().parents[1]
expected_files = {
    "android/gradle/wrapper/gradle-wrapper.jar": (
        "621008afc4f5d59357fcf06ffa644dd5aade5e091bdc363742710445f73cdaf8"
    ),
    "android/gradlew": "935f0ead6ef1b85b6854d6f0106ca4df3abd497d58221ded293305cbdcd76272",
    "android/gradlew.bat": "1f57a70282d724b25d7df9dc3f59ef8c7ee985b1eaa5cc06f7aa2b90ebcd5d0a",
    "tool/android_kotlin.init.gradle": "f67b056d4ce241481161ef29f0db2ea91e5b53e880e481de6f346600adeed0d4",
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
        data = (root / name).read_bytes()
        if not name.endswith(".jar"):
            data = data.replace(b"\r\n", b"\n")
        if sha256(data).hexdigest() != expected:
            raise SystemExit(f"Gradle Wrapper digest mismatch: {name}")
    path = root / "android/gradle/wrapper/gradle-wrapper.properties"
    lines = path.read_text(encoding="ascii").splitlines()
    expected = [f"{key}={value}" for key, value in expected_properties.items()]
    if sorted(lines) != sorted(expected):
        raise SystemExit("Gradle Wrapper configuration differs from the verified pin")


if __name__ == "__main__":
    verify()
    print("Verified Gradle 9.9.2 Wrapper, distribution checksum pin and Kotlin initialization script")
