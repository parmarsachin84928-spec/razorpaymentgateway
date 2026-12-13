package com.sachin.razorpay.entity;

import com.sachin.razorpay.enums.PaymentMethod;
import com.sachin.razorpay.enums.PaymentStatus;
import jakarta.persistence.*;
import lombok.*;
import org.hibernate.annotations.CreationTimestamp;
import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.annotations.UpdateTimestamp;
import org.hibernate.type.SqlTypes;

import java.time.Instant;

@Entity
@Table(name = "payments")
@Getter
@Setter
@NoArgsConstructor
@AllArgsConstructor
@Builder
public class Payment {

    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    /** Exposed in APIs, e.g. pay_xxxxxxxx */
    @Column(name = "public_id", nullable = false, unique = true, length = 40)
    private String publicId;

    @ManyToOne(fetch = FetchType.LAZY, optional = false)
    @JoinColumn(name = "order_id", nullable = false)
    private Order order;

    @ManyToOne(fetch = FetchType.LAZY, optional = false)
    @JoinColumn(name = "merchant_id", nullable = false)
    private Merchant merchant;

    @Column(nullable = false)
    private long amount;

    @JdbcTypeCode(SqlTypes.CHAR)
    @Column(nullable = false, length = 3)
    @Builder.Default
    private String currency = "INR";

    @Enumerated(EnumType.STRING)
    @JdbcTypeCode(SqlTypes.VARCHAR)
    @Column(nullable = false, length = 20)
    private PaymentMethod method;

    @Enumerated(EnumType.STRING)
    @JdbcTypeCode(SqlTypes.VARCHAR)
    @Column(nullable = false, length = 30)
    @Builder.Default
    private PaymentStatus status = PaymentStatus.CREATED;

    // Masked / test data only. NEVER store a full card number or CVV.
    @JdbcTypeCode(SqlTypes.CHAR)
    @Column(name = "card_last4", length = 4)
    private String cardLast4;

    @Column(name = "card_network", length = 20)
    private String cardNetwork;

    @Column(name = "upi_vpa", length = 100)
    private String upiVpa;

    @Column(name = "bank_code", length = 20)
    private String bankCode;

    // Simulated bank response
    @Column(name = "bank_reference", length = 60)
    private String bankReference;

    @Column(name = "error_code", length = 40)
    private String errorCode;

    @Column(name = "error_message")
    private String errorMessage;

    // Money breakdown, filled at capture (all in paise)
    @Column(name = "fee_amount", nullable = false)
    private long feeAmount;

    @Column(name = "tax_amount", nullable = false)
    private long taxAmount;

    @Column(name = "amount_refunded", nullable = false)
    private long amountRefunded;

    @Column(name = "captured_at")
    private Instant capturedAt;

    @CreationTimestamp
    @Column(name = "created_at", nullable = false, updatable = false)
    private Instant createdAt;

    @UpdateTimestamp
    @Column(name = "updated_at", nullable = false)
    private Instant updatedAt;

    /** Optimistic locking: two concurrent captures cannot both succeed. */
    @Version
    private Long version;
}