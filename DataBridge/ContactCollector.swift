import Foundation
import Contacts

enum ContactCollector {
    static func collect(limit: Int = 800) async -> [String: Any] {
        let store = CNContactStore()
        let granted: Bool = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let guardFlag = ResumeGuard()
            store.requestAccess(for: .contacts) { ok, _ in
                if guardFlag.claim() {
                    continuation.resume(returning: ok)
                }
            }
        }
        guard granted else {
            return ["error": "通讯录未授权"]
        }

        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactJobTitleKey as CNKeyDescriptor,
            CNContactDepartmentNameKey as CNKeyDescriptor
        ]
        let request = CNContactFetchRequest(keysToFetch: keys)
        request.sortOrder = .givenName

        var contacts: [[String: Any]] = []
        var total = 0
        do {
            try store.enumerateContacts(with: request) { contact, stop in
                total += 1
                if contacts.count >= limit {
                    stop.pointee = true
                    return
                }
                var item: [String: Any] = [
                    "givenName": contact.givenName,
                    "familyName": contact.familyName,
                    "organization": contact.organizationName,
                    "jobTitle": contact.jobTitle,
                    "department": contact.departmentName
                ]
                if !contact.phoneNumbers.isEmpty {
                    item["phones"] = contact.phoneNumbers.map { $0.value.stringValue }
                }
                if !contact.emailAddresses.isEmpty {
                    item["emails"] = contact.emailAddresses.map { $0.value as String }
                }
                contacts.append(item)
            }
        } catch {
            return ["error": "读取通讯录失败：\(error.localizedDescription)"]
        }

        return [
            "total": total,
            "returned": contacts.count,
            "contacts": contacts
        ]
    }
}
