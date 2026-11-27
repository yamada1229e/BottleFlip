class PwaInfo {
  const PwaInfo({
    this.supported = false,
    this.installed = false,
    this.installable = false,
    this.offlineReady = false,
    this.updateReady = false,
  });

  final bool supported, installed, installable, offlineReady, updateReady;
}
