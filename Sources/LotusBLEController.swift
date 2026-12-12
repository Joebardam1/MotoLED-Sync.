import Foundation
import CoreBluetooth

@MainActor final class LotusBLEController: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var discovered: [CBPeripheral] = []
    @Published var connected = false
    @Published var isScanning = false
    @Published var status = "Appuie sur Rechercher pour détecter le boîtier."
    @Published var deviceDetails = "Aucun appareil analysé."
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private let expectedService = CBUUID(string: "FFF0")
    private let expectedWrite = CBUUID(string: "FFF3")
    private let expectedNotify = CBUUID(string: "FFF4")
    private var notifyCharacteristic: CBCharacteristic?
    private var pendingWrites: [Data] = []
    private var writePumpScheduled = false
    private var servicesFound: [CBUUID] = []

    override init() { super.init(); central = CBCentralManager(delegate: self, queue: .main) }

    func scan() {
        guard central.state == .poweredOn else { status = "Active le Bluetooth de l’iPhone et autorise son accès."; return }
        discovered.removeAll(); isScanning = true
        status = "Recherche BLE générale… (le boîtier doit être alimenté)"
        // Scan sans filtre : certains firmwares ne publient pas FFF0 dans l’annonce BLE.
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, self.isScanning else { return }
            self.central.stopScan(); self.isScanning = false
            self.status = self.discovered.isEmpty ? "Aucun appareil trouvé. Vérifie l’alimentation du boîtier et les autorisations Bluetooth." : "\(self.discovered.count) appareil(s) trouvé(s). Sélectionne le boîtier LED."
        }
    }

    func connect(_ device: CBPeripheral) {
        central.stopScan(); isScanning = false
        if let old = peripheral, old.state == .connected { central.cancelPeripheralConnection(old) }
        peripheral = device; writeCharacteristic = nil; connected = false
        device.delegate = self; status = "Connexion à \(device.name ?? "appareil sans nom")…"
        central.connect(device)
    }
    func disconnect() { if let peripheral { central.cancelPeripheralConnection(peripheral) } }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: status = "Bluetooth prêt. Lance une recherche."
        case .poweredOff: status = "Bluetooth désactivé sur l’iPhone."
        case .unauthorized: status = "Accès Bluetooth refusé dans les réglages iOS."
        case .unsupported: status = "Bluetooth LE non pris en charge."
        default: status = "Initialisation Bluetooth…"
        }
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        guard !discovered.contains(where: { $0.identifier == peripheral.identifier }) else { return }
        discovered.append(peripheral)
        if peripheral.name?.localizedCaseInsensitiveContains("MELK") == true || peripheral.name?.localizedCaseInsensitiveContains("LOTUS") == true {
            status = "Boîtier possible détecté : \(peripheral.name ?? "sans nom"). Sélectionne-le pour analyser ses services."
        }
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        status = "Connecté au niveau radio. Inventaire des services BLE…"
        peripheral.discoverServices(nil)
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) { status = "Connexion échouée : \(error?.localizedDescription ?? "erreur inconnue")" }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        connected = false; writeCharacteristic = nil; status = "Déconnecté."
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, let services = peripheral.services else { status = "Lecture des services impossible : \(error?.localizedDescription ?? "aucun service")"; return }
        servicesFound = services.map(\.uuid)
        deviceDetails = "Services détectés : " + (servicesFound.map(\.uuidString).joined(separator: ", "))
        guard let service = services.first(where: { $0.uuid == expectedService }) else {
            status = "Appareil connecté, mais service FFF0 absent. Protocole inconnu : aucune commande envoyée."
            for service in services { peripheral.discoverCharacteristics(nil, for: service) }
            return
        }
        peripheral.discoverCharacteristics(nil, for: service)
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil else { status = "Erreur de lecture des caractéristiques BLE."; return }
        let details = service.characteristics?.map { "\($0.uuid.uuidString) [\($0.properties)]" }.joined(separator: ", ") ?? "aucune"
        deviceDetails += "\n\(service.uuid.uuidString) : \(details)"
        guard service.uuid == expectedService else { return }
        if let notify = service.characteristics?.first(where: { $0.uuid == expectedNotify }), notify.properties.contains(.notify) {
            notifyCharacteristic = notify
            peripheral.setNotifyValue(true, for: notify)
        }
        guard let characteristic = service.characteristics?.first(where: { $0.uuid == expectedWrite }),
              characteristic.properties.contains(.writeWithoutResponse) || characteristic.properties.contains(.write) else { return }
        writeCharacteristic = characteristic
        connected = true
        status = "Contrôleur Lotus compatible détecté : FFF0 / FFF3. Commandes E1 prêtes."
    }

    private func send(_ bytes: [UInt8]) {
        guard connected, writeCharacteristic != nil else { status = "Commande impossible : connecte d’abord le contrôleur."; return }
        guard bytes.count == 9, bytes.first == 0x7E, bytes.last == 0xEF else { return }
        pendingWrites.append(Data(bytes))
        pumpWrites()
    }

    // Les contrôleurs LotusLamp X utilisent des trames E1 de 9 octets sur FFF3,
    // en écriture sans réponse. On espace les trames pour éviter de saturer le BLE.
    private func pumpWrites() {
        guard !writePumpScheduled, !pendingWrites.isEmpty,
              let peripheral, let characteristic = writeCharacteristic else { return }
        writePumpScheduled = true
        let payload = pendingWrites.removeFirst()
        let type: CBCharacteristicWriteType = characteristic.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        if type == .withoutResponse && !peripheral.canSendWriteWithoutResponse {
            pendingWrites.insert(payload, at: 0)
            writePumpScheduled = false
            return
        }
        peripheral.writeValue(payload, for: characteristic, type: type)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { [weak self] in
            guard let self else { return }
            self.writePumpScheduled = false
            self.pumpWrites()
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) { pumpWrites() }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error { deviceDetails += "\nNotification BLE : \(error.localizedDescription)" }
    }

    // Protocole E1 documenté pour LotusLamp X / MELK-OA10 : trames standard.
    // La correspondance exacte du firmware OA0000D reste à confirmer par essai réel.
    func sendRGB(_ r: UInt8, _ g: UInt8, _ b: UInt8, brightness: UInt8) {
        send([0x7E, 0x07, 0x05, 0x03, r, g, b, 0x10, 0xEF])
        sendBrightness(UInt8((Double(brightness) / 255.0 * 100.0).rounded()))
    }
    func sendPower(_ on: Bool) {
        // Trame couleur noire documentée = extinction sans recourir à une commande non documentée.
        if on { sendRGB(255, 255, 255, brightness: 255) }
        else { send([0x7E, 0x07, 0x05, 0x03, 0, 0, 0, 0x10, 0xEF]) }
    }
    func sendBrightness(_ value: UInt8) {
        let level = min(value, 100)
        send([0x7E, 0x07, 0x01, level, 0xFF, 0xFF, 0xFF, 0x00, 0xEF])
    }
    func sendSpeed(_ value: UInt8) {
        let level = min(value, 100)
        send([0x7E, 0x04, 0x02, level, 0xFF, 0xFF, 0xFF, 0x00, 0xEF])
    }
    func sendMode(_ mode: UInt8) {
        send([0x7E, 0x07, 0x03, mode, 0xFF, 0xFF, 0xFF, 0x00, 0xEF])
    }
}
