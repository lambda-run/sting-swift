import UIKit
import StingLink

@MainActor
final class ShortCodePairingController: UITableViewController {
    private let discovery = NearbyPairingDiscovery()
    private var devices: [NearbyPairingMac] = []
    private var operation: Task<Void, Never>?
    private let paired: @MainActor (LinkPairing) -> Void
    private let hint = UILabel()
    init(paired: @escaping @MainActor (LinkPairing) -> Void) {
        self.paired = paired
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Connect with code"
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .cancel,
            primaryAction: UIAction { [weak self] _ in
                self?.operation?.cancel()
                self?.discovery.stop()
                self?.dismiss(animated: true)
            })
        hint.text =
            "Open Workspace → Connect iPhone → New code in Sting on your Mac.\n\nKeep Wi-Fi enabled on both devices. Nearby Macs will appear here."
        hint.numberOfLines = 0
        hint.textAlignment = .center
        hint.textColor = .secondaryLabel
        hint.font = .preferredFont(forTextStyle: .body)
        hint.adjustsFontForContentSizeCategory = true
        tableView.backgroundView = hint
        discovery.changed = { [weak self] devices in
            guard let self else { return }
            self.devices = devices
            self.tableView.backgroundView = devices.isEmpty ? self.hint : nil
            self.tableView.reloadData()
        }
        discovery.failed = { [weak self] error in self?.hint.text = error }
        discovery.start()
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if navigationController?.isBeingDismissed == true || isBeingDismissed {
            discovery.stop()
            operation?.cancel()
        }
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        devices.count
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath)
        -> UITableViewCell
    {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.text = devices[indexPath.row].name
        cell.detailTextLabel?.text = "Enter the code shown on this Mac"
        cell.imageView?.image = UIImage(systemName: "laptopcomputer")
        cell.accessoryType = .disclosureIndicator
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard operation == nil, devices.indices.contains(indexPath.row) else { return }
        let mac = devices[indexPath.row]
        let prompt = UIAlertController(
            title: "Code from your Mac",
            message: "Enter the eight-digit code shown in Sting on \(mac.name).",
            preferredStyle: .alert)
        prompt.addTextField { field in
            field.placeholder = "1234 5678"
            field.keyboardType = .numberPad
            field.textContentType = .oneTimeCode
            field.accessibilityLabel = "Eight-digit pairing code"
        }
        prompt.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        prompt.addAction(
            UIAlertAction(title: "Pair", style: .default) { [weak self, weak prompt] _ in
                guard let self, let code = prompt?.textFields?.first?.text else { return }
                self.connect(mac, code: code)
            })
        present(prompt, animated: true)
    }
    private func connect(_ mac: NearbyPairingMac, code: String) {
        title = "Pairing…"
        tableView.isUserInteractionEnabled = false
        operation = Task { [weak self] in
            guard let self else { return }
            defer {
                operation = nil
                title = "Connect with code"
                tableView.isUserInteractionEnabled = true
            }
            do {
                let pairing = try await ShortCodePairingClient.pair(with: mac, code: code)
                try Task.checkCancellation()
                discovery.stop()
                dismiss(animated: true) { [paired] in paired(pairing) }
            } catch is CancellationError {} catch {
                let alert = UIAlertController(
                    title: "Could not pair", message: error.localizedDescription,
                    preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                present(alert, animated: true)
            }
        }
    }
}
